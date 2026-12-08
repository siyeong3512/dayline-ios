import SwiftUI

/// 액티비티: 요리·공부 같은 취미 기록이 들어올 자리 (아직 준비 중)
struct ActivityView: View {
    var body: some View {
        Screen(title: "액티비티") {
            VStack(spacing: 12) {
                IconBadge(systemImage: "play.rectangle.fill", bg: Palette.soft(5), fg: Palette.strong(5), size: 56)
                Text("취미 기록이 여기 모여요")
                    .font(.system(size: Typo.heading, weight: .bold))
                    .foregroundStyle(Theme.text)
                Text("요리, 공부처럼 꾸준히 하는 일을 곧 기록할 수 있어요")
                    .font(.system(size: Typo.small))
                    .foregroundStyle(Theme.faint)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .card(vertical: 36)
        }
    }
}
