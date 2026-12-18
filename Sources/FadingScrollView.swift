import SwiftUI

private struct VerticalContentFrames: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct VerticalViewportHeights: PreferenceKey {
    static var defaultValue: [UUID: CGFloat] = [:]
    static func reduce(value: inout [UUID: CGFloat], nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Each viewport measures its own content, including when scroll views are nested.
struct FadingVerticalScroll<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var coordinateSpace = UUID()
    @State private var contentFrame = CGRect.zero
    @State private var viewportHeight: CGFloat = 0
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let fadeTop = contentFrame.minY < -2
        let fadeBottom = contentFrame.maxY > viewportHeight + 2 && viewportHeight > 0
        ScrollView(.vertical, showsIndicators: false) {
            content.background {
                GeometryReader { geometry in
                    Color.clear.preference(key: VerticalContentFrames.self,
                                           value: [coordinateSpace: geometry.frame(in: .named(coordinateSpace))])
                }
            }
        }
        .coordinateSpace(name: coordinateSpace)
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: VerticalViewportHeights.self,
                                       value: [coordinateSpace: geometry.size.height])
            }
        }
        .onPreferenceChange(VerticalContentFrames.self) { frames in
            contentFrame = frames[coordinateSpace] ?? .zero
        }
        .onPreferenceChange(VerticalViewportHeights.self) { heights in
            viewportHeight = heights[coordinateSpace] ?? 0
        }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [fadeTop ? .clear : .black, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 16)
                Rectangle().fill(.black)
                LinearGradient(colors: [.black, fadeBottom ? .clear : .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 16)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: fadeTop)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: fadeBottom)
    }
}
