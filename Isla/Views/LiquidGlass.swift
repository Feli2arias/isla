import AppKit
import ObjectiveC
import SwiftUI

/// How the glass looks. Mirrors Apple's two public styles plus the private "recipe" (variant)
/// that Canopy-style apps use for a crisper, more refractive look.
struct GlassLook: Equatable {
    var isClear: Bool
    /// Private NSGlassEffectView recipe, 0...19. 11 is the crisp, bright one.
    var variant: Int
    var tint: Color?
}

/// Real Liquid Glass from AppKit (`NSGlassEffectView`), usable as a SwiftUI background.
///
/// Two private touches make it look like Apple's own panels inside a borderless window:
/// the glass recipe (`set_variant:`), and telling every backdrop layer to sample the live
/// desktop at full scale (`windowServerAware`), which fixes the blurry, stale backdrop that
/// borderless windows otherwise get.
struct GlassSurface: NSViewRepresentable {
    var look: GlassLook
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> GlassBackdropView {
        let view = GlassBackdropView()
        view.apply(look: look, cornerRadius: cornerRadius)
        return view
    }

    func updateNSView(_ view: GlassBackdropView, context: Context) {
        view.apply(look: look, cornerRadius: cornerRadius)
    }
}

final class GlassBackdropView: NSView {
    private let glass = NSGlassEffectView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        glass.translatesAutoresizingMaskIntoConstraints = false
        glass.appearance = NSAppearance(named: .darkAqua)  // dark glass keeps white text readable
        addSubview(glass)
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var applied: (GlassLook, CGFloat)?

    func apply(look: GlassLook, cornerRadius: CGFloat) {
        if let applied, applied.0 == look, applied.1 == cornerRadius { return }
        applied = (look, cornerRadius)
        glass.style = look.isClear ? .clear : .regular
        glass.cornerRadius = cornerRadius
        glass.tintColor = look.tint.map { NSColor($0) }
        GlassTweaks.setVariant(look.variant, on: glass)
        sharpenSoon()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sharpenSoon()
    }

    override func layout() {
        super.layout()
        GlassTweaks.sharpenBackdrops(in: glass.layer)
    }

    /// Backdrop layers are created lazily, so apply the fix a few times after changes.
    private func sharpenSoon() {
        for delay in [0.0, 0.1, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                GlassTweaks.sharpenBackdrops(in: self?.glass.layer)
            }
        }
    }
}

enum GlassTweaks {
    private typealias VariantSetter = @convention(c) (AnyObject, Selector, Int) -> Void
    private static let variantSelector = NSSelectorFromString("set_variant:")

    /// The private setter, only while it still is `-(void)set_variant:(NSInteger)`. Checked once;
    /// if Apple changes or removes it, this is nil and the public glass is used as is.
    private static let variantSetter: VariantSetter? = {
        guard let method = class_getInstanceMethod(NSGlassEffectView.self, variantSelector),
              method_getNumberOfArguments(method) == 3 else { return nil }  // self, _cmd, variant
        var returnType = [CChar](repeating: 0, count: 8)
        var argumentType = [CChar](repeating: 0, count: 8)
        method_getReturnType(method, &returnType, returnType.count)
        method_getArgumentType(method, 2, &argumentType, argumentType.count)
        // "v" = void, "q" = NSInteger (64-bit).
        guard String(cString: returnType) == "v", String(cString: argumentType) == "q" else { return nil }
        return unsafeBitCast(method_getImplementation(method), to: VariantSetter.self)
    }()

    static func setVariant(_ variant: Int, on view: NSGlassEffectView) {
        guard let setter = variantSetter, view.responds(to: variantSelector) else { return }
        setter(view, variantSelector, min(max(variant, 0), 19))
    }

    static func sharpenBackdrops(in layer: CALayer?) {
        guard let layer else { return }
        // Private keys: check they still exist so a future macOS can't crash us.
        if NSStringFromClass(type(of: layer)).contains("CABackdropLayer") {
            if layer.responds(to: NSSelectorFromString("setWindowServerAware:")) {
                layer.setValue(true, forKey: "windowServerAware")
            }
            if layer.responds(to: NSSelectorFromString("setScale:")) {
                layer.setValue(1.0, forKey: "scale")
            }
        }
        layer.sublayers?.forEach(sharpenBackdrops)
    }
}

extension AppState {
    /// The glass look chosen in settings, tinted with the theme if wanted.
    var glassLook: GlassLook {
        let settings = settings
        return GlassLook(
            isClear: settings.glassClear,
            variant: settings.glassVariant,
            tint: settings.glassTinted ? themeColors.accent.opacity(0.22) : nil
        )
    }
}
