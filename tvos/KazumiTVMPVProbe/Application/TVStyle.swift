import SwiftUI

/// Adapted from the original Kazumi dark canvas, green T80 accent and 0.65 cover ratio.
enum TVStyle {
    static let canvas = Color(white: 0.055)
    static let accent = Color(red: 161/255, green: 211/255, blue: 154/255)
    static let panel = Color.white.opacity(0.055)
}

struct TVBackdrop: View {
    let item: BangumiItem
    var body: some View {
        GeometryReader { geometry in
            TVPosterImage(item: item).frame(width: geometry.size.width, height: geometry.size.height)
                .blur(radius: 45).opacity(0.35)
                .overlay { LinearGradient(colors: [.black.opacity(0.15), TVStyle.canvas], startPoint: .topTrailing, endPoint: .bottomLeading) }
        }.clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct TVSectionHeading: View {
    let title: String
    let subtitle: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title2.bold())
            Spacer()
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
        }
    }
}
