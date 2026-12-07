import SwiftUI

struct LiveTabView: View {
    var body: some View {
        HStack(spacing: 10) {
            NowPlayingCard().frame(maxWidth: .infinity)
            ClipboardCard().frame(maxWidth: .infinity)
            TodayCard().frame(width: 178)
            SystemCard().frame(width: 164)
        }
    }
}
