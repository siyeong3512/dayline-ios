import SwiftUI

/// 설정 > AI 문구: Claude API 키를 키체인에 넣고, 나만의 말투로 새 문장을 만들어 섞어 쓴다
struct AISection: View {
    @EnvironmentObject var store: Store
    @State private var enabled = AIWriter.enabled
    @State private var model = AIWriter.model
    @State private var hasKey = AIWriter.hasKey
    @State private var keyInput = ""
    @State private var busy = false
    @State private var message = AIWriter.lastMessage

    var body: some View {
        Section {
            if hasKey {
                Toggle("AI로 새 문장 섞기", isOn: $enabled)
                    .onChange(of: enabled) { _, on in
                        AIWriter.enabled = on
                        if on { generate(force: false) } else { store.reschedule() }
                    }
                Picker("모델", selection: $model) {
                    ForEach(AIWriter.Model.allCases) { Text($0.label).tag($0) }
                }
                .onChange(of: model) { _, m in AIWriter.model = m }
                Button {
                    generate(force: true)
                } label: {
                    HStack {
                        Text("지금 새로 만들기")
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(busy || !enabled)
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                Button("API 키 지우기", role: .destructive) {
                    AIWriter.setKey("")
                    AIWriter.enabled = false
                    hasKey = false
                    enabled = false
                    store.reschedule()
                }
            } else {
                SecureField("Anthropic API 키 (sk-ant-…)", text: $keyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("저장하고 켜기") {
                    AIWriter.setKey(keyInput)
                    keyInput = ""
                    hasKey = AIWriter.hasKey
                    if hasKey {
                        AIWriter.enabled = true
                        enabled = true
                        generate(force: true)
                    }
                }
                .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("AI 문구")
        } footer: {
            Text("‘나만의 말투’ 파일을 예시로 Claude가 같은 결의 알림·카드 문장을 하루 한 번 새로 만들어, 파일 문장과 섞어 보내요. 이때 말투 예시 문장이 Anthropic 서버로 전송돼요. 일정 이름·장소는 보내지 않아요. 실패하거나 인터넷이 없으면 파일 문장만 써요. API 키는 이 아이폰의 키체인에만 저장돼요.")
        }
    }

    private func generate(force: Bool) {
        busy = true
        Task {
            let changed = await AIWriter.refreshIfNeeded(settings: store.settings, force: force)
            if changed { store.reschedule() }
            message = AIWriter.lastMessage ?? (changed ? nil : "쓰고 있는 ‘나만의 말투’가 없거나 이미 오늘 만들었어요.")
            busy = false
        }
    }
}
