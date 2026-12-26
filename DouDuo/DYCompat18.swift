// iOS 18 兼容垫片（DouDuo-iOS18 改动）。
//
// DouDuo 上游最低系统是 iOS 26，代码里直接用了几个 iOS 26 / 27.1 才有的
// SwiftUI API。只把 deployment target 降到 18.0 的话，编译器会在这些调用处
// 报错。本文件把它们包成带 `#available` 回退的扩展，调用处改用垫片：
//
// - ddGlassEffect：iOS 26+ 用 Liquid Glass，iOS 18 回退 .ultraThinMaterial
//   （和 Theme.swift 的 ddGlassCircle / ddGlassCapsule、DouyinDuoLayout 的
//   dyPanelGlass 同一套回退）。注意：不能直接把 SwiftUI 的 `Glass` 类型当
//   参数传（Glass 本身只在 iOS 26+ 存在，签名里引用它在 deployment 18 下
//   编不过），所以用自有的 DDGlassKind 枚举描述效果。
// - ddScrollEdgeEffectHidden：iOS 26+ 透传，iOS 18 是空操作。
// - ddToolbarMinimizationNever：iOS 27.1+ 透传（CI 注释把
//   toolbarMinimizationBehavior 归到 27.1 API 一组；若上游证实它是 26 的，
//   把这里的 27.1 改成 26.0 即可），低于 27.1 是空操作。
// - ddGlassProminentButtonStyle：iOS 26+ 用 .glassProminent，iOS 18 用
//   .borderedProminent。
//
// 27.1 的折叠屏经典布局（reservedRegions / DeviceHinge / axisBehavior /
// toolbarVerticalBehavior / sharedBackgroundVisibility / toolbarVerticalEdge）
// 本来就有 @available / #available 守卫，不用垫片，iOS 18 上只是不启用。
// onScrollGeometryChange（18+）、scrollTargetBehavior（17+）、
// toolbarBackgroundVisibility（16+）在 18 上本来就能用，不用动。
// 编译仍需 Xcode 27 SDK（代码里有 iOS 27.1 的 API），只降 deployment target。
import SwiftUI

/// 垫片内部用的玻璃效果描述（不直接引用 SwiftUI 的 `Glass` 类型）。
enum DDGlassKind {
    case regular
    case interactive
    case interactiveEnabled(Bool)
    case identity
    /// 上游 3.0 概念界面用的带色玻璃；iOS 18 回退同色半透明底。
    case tint(Color)
    /// 上游 3.3.0 Theme 用的带色可交互玻璃；iOS 18 回退同色半透明底。
    case tintInteractive(Color)
    /// 上游 3.0 概念界面用的透明玻璃；iOS 18 回退 ultraThinMaterial。
    case clear
}

extension View {
    @ViewBuilder
    func ddGlassEffect<S: Shape>(_ kind: DDGlassKind = .regular, in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            switch kind {
            case .regular:
                self.glassEffect(.regular, in: shape)
            case .interactive:
                self.glassEffect(.regular.interactive(), in: shape)
            case .interactiveEnabled(let enabled):
                self.glassEffect(.regular.interactive(enabled), in: shape)
            case .identity:
                self.glassEffect(.identity, in: shape)
            case .tint(let color):
                self.glassEffect(.regular.tint(color), in: shape)
            case .tintInteractive(let color):
                self.glassEffect(.regular.tint(color).interactive(), in: shape)
            case .clear:
                self.glassEffect(.clear, in: shape)
            }
        } else if case .identity = kind {
            self
        } else if case .tintInteractive(let color) = kind {
            self.background(color, in: shape)
        } else if case .tint(let color) = kind {
            self.background(color, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }

    @ViewBuilder
    func ddScrollEdgeEffectHidden(_ hidden: Bool = true, for edges: Edge.Set = .all) -> some View {
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectHidden(hidden, for: edges)
        } else {
            self
        }
    }

    @ViewBuilder
    func ddToolbarMinimizationNever(for bar: ToolbarPlacement) -> some View {
        if #available(iOS 27.1, *) {
            self.toolbarMinimizationBehavior(.never, for: bar)
        } else {
            self
        }
    }

    @ViewBuilder
    func ddGlassProminentButtonStyle() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }
}
