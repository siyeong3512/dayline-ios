import Foundation

/// Claude API로 '나만의 말투'와 같은 결의 새 문장을 만들어 둔다.
/// 알림은 미리 예약하는 방식이라, 말투마다 하루 한 번 문장 묶음을 만들어 저장해 두고
/// 알림·카드 문장을 고를 때 말투 파일 문장과 섞어 쓴다. 실패하거나 꺼져 있으면 파일 문장만 쓴다.
enum AIWriter {
    enum Model: String, CaseIterable, Identifiable {
        case haiku = "claude-haiku-5-5"
        case sonnet = "claude-sonnet-5-5"
        var id: String { rawValue }
        var label: String { self == .haiku ? "Haiku 5.5 (저렴)" : "Sonnet 5.5 (말투 더 정확)" }
    }

    /// 말투 하나에 대해 만들어 둔 문장
    struct Pool: Codable {
        var early: [String] = []
        var soon: [String] = []
        var urgent: [String] = []
        var cardEarly: [String] = []
        var cardSoon: [String] = []
        var cardUrgent: [String] = []
        var made = Date()

        var total: Int {
            let notif: Int = early.count + soon.count + urgent.count
            let cards: Int = cardEarly.count + cardSoon.count + cardUrgent.count
            return notif + cards
        }

        func lines(stage: Int, card: Bool) -> [String] {
            switch (stage, card) {
            case (0, false): return early
            case (1, false): return soon
            case (_, false): return urgent
            case (0, true): return cardEarly
            case (1, true): return cardSoon
            default: return cardUrgent
            }
        }
    }

    enum AIError: LocalizedError {
        case noKey, badKey, refused, http(Int, String), parse
        var errorDescription: String? {
            switch self {
            case .noKey: return "API 키가 없어요."
            case .badKey: return "API 키가 맞지 않아요. 콘솔에서 다시 확인해 주세요."
            case .refused: return "AI가 이번 요청을 거절했어요. 말투 파일 문장으로 보낼게요."
            case .http(let code, let msg): return "요청 실패(\(code)): \(msg)"
            case .parse: return "AI 답을 읽지 못했어요."
            }
        }
    }

    // MARK: 설정 (기기 안에만)

    private static let d = UserDefaults.standard
    private static let keyAccount = "anthropic-api-key"
    static let refreshInterval: TimeInterval = 24 * 3600

    static var enabled: Bool {
        get { d.bool(forKey: "aiLines") }
        set { d.set(newValue, forKey: "aiLines") }
    }
    static var model: Model {
        get { Model(rawValue: d.string(forKey: "aiModel") ?? "") ?? .haiku }
        set { d.set(newValue.rawValue, forKey: "aiModel") }
    }
    static var apiKey: String? { Keychain.get(keyAccount) }
    static var hasKey: Bool { !(apiKey ?? "").isEmpty }
    static func setKey(_ k: String) {
        let t = k.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { Keychain.delete(keyAccount) } else { Keychain.set(t, for: keyAccount) }
    }
    static var lastMessage: String? {
        get { d.string(forKey: "aiLastMessage") }
        set { d.set(newValue, forKey: "aiLastMessage") }
    }

    // MARK: 저장한 문장

    private static var pools: [String: Pool] = {
        guard let data = d.data(forKey: "aiPools"),
              let p = try? JSONDecoder().decode([String: Pool].self, from: data) else { return [:] }
        return p
    }()
    private static func save() {
        if let data = try? JSONEncoder().encode(pools) { d.set(data, forKey: "aiPools") }
    }

    /// 말투 파일 내용이 바뀌면(다시 가져오기) 새로 만든다
    static func key(_ t: CustomTone) -> String {
        let all = (t.early + t.soon + t.urgent + t.cardEarly + t.cardSoon + t.cardUrgent).joined(separator: "|")
        return t.id + "|" + String(Nag.stableHash(all))
    }

    /// 알림·카드 문장 고를 때 섞어 쓸 AI 문장 (꺼져 있거나 없으면 빈 배열)
    static func lines(for t: CustomTone, stage: Int, card: Bool) -> [String] {
        guard enabled, hasKey, let p = pools[key(t)] else { return [] }
        return p.lines(stage: stage, card: card)
    }

    static func pool(for t: CustomTone) -> Pool? { pools[key(t)] }

    // MARK: 만들기

    /// 쓰고 있는 말투(기본·보낸 사람들) 중 문장이 없거나 하루 지난 것만 새로 만든다. 새로 만든 게 있으면 true
    @discardableResult
    static func refreshIfNeeded(settings: AppSettings, force: Bool = false) async -> Bool {
        guard enabled, hasKey else { return false }
        var ids = Set(settings.people.compactMap { $0.tone == .custom ? $0.customToneID : nil })
        if let id = settings.customToneID { ids.insert(id) }
        let tones = settings.toneLibrary.filter { ids.contains($0.id) && $0.isUsable }
        var changed = false
        for t in tones {
            let k = key(t)
            if !force, let p = pools[k], Date().timeIntervalSince(p.made) < refreshInterval { continue }
            do {
                let p = try await generate(t)
                pools[k] = p
                changed = true
                lastMessage = "\(Day.format(Date(), "MMMdEjm")) · ‘\(t.name)’ 새 문장 \(p.total)개"
            } catch {
                lastMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
        if changed {
            // 지금 쓰지 않는 옛 말투 문장은 정리
            let live = Set(tones.map(key))
            pools = pools.filter { live.contains($0.key) }
            save()
        }
        return changed
    }

    private static let system = """
    너는 일정 알림 앱 '핑'의 문구 작가야. 사용자가 주는 말투 예시를 보고, 같은 사람이 카톡으로 보낸 것 같은 새 문장을 만든다.

    규칙:
    - 일정 정보 자리표시자는 {title}(일정 이름), {left}(남은 시간, 예: '30분', '2시간'), {place}(장소)만 쓴다. 다른 중괄호는 쓰지 않는다. 자리표시자는 문장마다 0~2개 정도.
    - early는 2시간 넘게 남았을 때, soon은 30분~1시간 남았을 때, urgent는 10분 안쪽으로 남았을 때 보내는 알림이다. 남은 시간에 맞게 여유·재촉 정도를 다르게 한다.
    - 알림 문장(early, soon, urgent)은 예시처럼 짧은 메시지를 여러 번 나눠 보내는 느낌으로, 조각 사이를 줄바꿈 문자로 나눈다(2~3조각).
    - 카드 문장(cardEarly, cardSoon, cardUrgent)은 잠금화면 카드에 한 줄로 뜬다. 줄바꿈 없이 25자 안팎. 카드 예시가 있으면 그 결(잔소리·일침)을 따르고, 없으면 알림 말투로 살짝 잔소리하듯 쓴다.
    - 말투 예시의 호칭, 어미, 맞춤법 습관, ㅋㅋ·이모티콘 쓰는 정도를 그대로 따른다. 예시 문장을 그대로 베끼지 않는다.
    - 각 배열에 서로 다른 문장 8개씩.
    """

    private static func generate(_ t: CustomTone) async throws -> Pool {
        guard let apiKey, !apiKey.isEmpty else { throw AIError.noKey }

        struct Examples: Encodable { let early, soon, urgent, cardEarly, cardSoon, cardUrgent: [String] }
        let ex = Examples(early: t.early, soon: t.soon, urgent: t.urgent,
                          cardEarly: t.cardEarly, cardSoon: t.cardSoon, cardUrgent: t.cardUrgent)
        let exJSON = String(data: (try? JSONEncoder().encode(ex)) ?? Data(), encoding: .utf8) ?? "{}"

        // JSON 본문은 단계별로 타입을 적어 둔다 (섞인 딕셔너리 리터럴은 컴파일러가 추론하지 못함)
        let item: [String: Any] = ["type": "string"]
        let arr: [String: Any] = ["type": "array", "items": item]
        let fields = ["early", "soon", "urgent", "cardEarly", "cardSoon", "cardUrgent"]
        var props: [String: Any] = [:]
        for f in fields { props[f] = arr }
        let schema: [String: Any] = [
            "type": "object",
            "properties": props,
            "required": fields,
            "additionalProperties": false
        ]
        let format: [String: Any] = ["type": "json_schema", "schema": schema]
        let outputConfig: [String: Any] = ["effort": "low", "format": format]
        let prompt = "말투 예시(JSON):\n" + exJSON + "\n\n이 말투로 새 문장을 만들어 줘."
        let message: [String: Any] = ["role": "user", "content": prompt]
        let body: [String: Any] = [
            "model": model.rawValue,
            "max_tokens": 8000,
            "system": system,
            "output_config": outputConfig,
            "messages": [message]
        ]

        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard code == 200 else {
            if code == 401 { throw AIError.badKey }
            let msg = ((json?["error"] as? [String: Any])?["message"] as? String) ?? "알 수 없는 오류"
            throw AIError.http(code, msg)
        }
        if json?["stop_reason"] as? String == "refusal" { throw AIError.refused }
        let text = (json?["content"] as? [[String: Any]])?
            .first { $0["type"] as? String == "text" }?["text"] as? String
        guard let text, let out = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: [String]] else {
            throw AIError.parse
        }

        func clean(_ a: [String]?, card: Bool) -> [String] {
            (a ?? []).compactMap { raw in
                var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if card { s = s.replacingOccurrences(of: "\n", with: " ") }
                // 모르는 자리표시자가 있으면 버린다
                let stripped = ["{title}", "{left}", "{place}"].reduce(s) { $0.replacingOccurrences(of: $1, with: "") }
                guard !s.isEmpty, s.count <= (card ? 60 : 140),
                      !stripped.contains("{"), !stripped.contains("}") else { return nil }
                return s
            }
        }
        let p = Pool(early: clean(out["early"], card: false), soon: clean(out["soon"], card: false),
                     urgent: clean(out["urgent"], card: false), cardEarly: clean(out["cardEarly"], card: true),
                     cardSoon: clean(out["cardSoon"], card: true), cardUrgent: clean(out["cardUrgent"], card: true))
        guard !(p.early.isEmpty && p.soon.isEmpty && p.urgent.isEmpty) else { throw AIError.parse }
        return p
    }
}
