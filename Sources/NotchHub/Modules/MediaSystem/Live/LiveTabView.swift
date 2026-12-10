import SwiftUI

struct LiveTabView: View {
    var body: some View {
        HStack(spacing: 10) {
            NowPlayingCard().frame(maxWidth: .infinity)
            ClipboardCard().frame(maxWidth: .infinity)
            TimerCard().frame(width: 168)
            SystemCard().frame(width: 164)
        }
    }
}
