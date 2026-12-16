import AppKit
import QuartzCore
import TokenisleCore

/// Native Core Animation + Metal-composited backdrop for Full-Screen Focus Mode.
///
/// Uses analytical `CAGradientLayer`s (`.radial` and `.conic`) and `NSVisualEffectView`
/// behind-window vibrancy so every transition frame renders at native Retina resolution at up to
/// 120 FPS with zero SwiftUI `.blur(...)` or full-screen `.mask(...)` rebuilds.
@MainActor
final class StandbyBackdropView: NSView {
    private let blurView = NSVisualEffectView()
    private let canvasView = NSView()

    private let curtainLayer = CAGradientLayer()
    private let ambientCenterLayer = CAGradientLayer()
    private let ambientTopLayer = CAGradientLayer()
    private let wavefrontEchoLayer = CAGradientLayer()
    private let echoMaskLayer = CAGradientLayer()
    private let wavefrontPrimaryLayer = CAGradientLayer()
    private let primaryMaskLayer = CAGradientLayer()
    private let islandGlowLayer = CAGradientLayer()

    private var islandOrigin: CGPoint = .zero
    private var accentColor: NSColor = NSColor(srgbRed: 0.35, green: 0.52, blue: 0.98, alpha: 1)
    private var lastProgress: Double = 0
    private var lastSettled: Bool = false
    private var lastReduceMotion: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    private func setupLayers() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        blurView.material = .hudWindow
        blurView.blendingMode = .behindWindow
        blurView.state = .active
        blurView.appearance = NSAppearance(named: .darkAqua)
        blurView.alphaValue = 0
        blurView.isHidden = true
        addSubview(blurView)

        canvasView.wantsLayer = true
        canvasView.layer?.backgroundColor = NSColor.clear.cgColor
        canvasView.layer?.masksToBounds = true
        addSubview(canvasView)

        guard let root = canvasView.layer else { return }

        let oledSolid = NSColor(srgbRed: 0.014, green: 0.015, blue: 0.022, alpha: 1).cgColor
        let oledMid = NSColor(srgbRed: 0.014, green: 0.015, blue: 0.022, alpha: 0.78).cgColor
        let oledSoft = NSColor(srgbRed: 0.014, green: 0.015, blue: 0.022, alpha: 0.26).cgColor
        let oledClear = NSColor(srgbRed: 0.014, green: 0.015, blue: 0.022, alpha: 0).cgColor

        curtainLayer.type = .radial
        curtainLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        curtainLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        curtainLayer.colors = [oledSolid, oledSolid, oledMid, oledSoft, oledClear]
        curtainLayer.locations = [0.0, 0.68, 0.82, 0.93, 1.0]
        curtainLayer.opacity = 0
        root.addSublayer(curtainLayer)

        ambientCenterLayer.type = .radial
        ambientCenterLayer.startPoint = CGPoint(x: 0.5, y: 0.55)
        ambientCenterLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        ambientCenterLayer.colors = [
            NSColor(srgbRed: 0.25, green: 0.35, blue: 0.90, alpha: 0.22).cgColor,
            NSColor.clear.cgColor
        ]
        ambientCenterLayer.locations = [0.0, 1.0]
        ambientCenterLayer.opacity = 0
        root.addSublayer(ambientCenterLayer)

        ambientTopLayer.type = .radial
        ambientTopLayer.startPoint = CGPoint(x: 0.5, y: 0.88)
        ambientTopLayer.endPoint = CGPoint(x: 1.0, y: 0.25)
        ambientTopLayer.opacity = 0
        root.addSublayer(ambientTopLayer)

        wavefrontEchoLayer.type = .conic
        wavefrontEchoLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        wavefrontEchoLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        echoMaskLayer.type = .radial
        echoMaskLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        echoMaskLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        echoMaskLayer.colors = [
            NSColor.clear.cgColor,
            NSColor(white: 1, alpha: 0.72).cgColor,
            NSColor.clear.cgColor
        ]
        echoMaskLayer.locations = [0.76, 0.86, 0.95]
        wavefrontEchoLayer.mask = echoMaskLayer
        wavefrontEchoLayer.opacity = 0
        wavefrontEchoLayer.isHidden = true
        root.addSublayer(wavefrontEchoLayer)

        wavefrontPrimaryLayer.type = .conic
        wavefrontPrimaryLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        wavefrontPrimaryLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        primaryMaskLayer.type = .radial
        primaryMaskLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        primaryMaskLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        primaryMaskLayer.colors = [
            NSColor.clear.cgColor,
            NSColor(white: 1, alpha: 0.22).cgColor,
            NSColor(white: 1, alpha: 0.88).cgColor,
            NSColor(white: 1, alpha: 0.22).cgColor,
            NSColor.clear.cgColor
        ]
        primaryMaskLayer.locations = [0.76, 0.84, 0.89, 0.94, 0.99]
        wavefrontPrimaryLayer.mask = primaryMaskLayer
        wavefrontPrimaryLayer.opacity = 0
        wavefrontPrimaryLayer.isHidden = true
        root.addSublayer(wavefrontPrimaryLayer)

        islandGlowLayer.type = .radial
        islandGlowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        islandGlowLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        islandGlowLayer.bounds = CGRect(x: 0, y: 0, width: 200, height: 96)
        islandGlowLayer.opacity = 0
        islandGlowLayer.isHidden = true
        root.addSublayer(islandGlowLayer)

        applyAccentColors()
    }

    func configure(islandOriginInWindow: CGPoint, accentColor: NSColor) {
        self.islandOrigin = islandOriginInWindow
        self.accentColor = accentColor.usingColorSpace(.sRGB) ?? accentColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyAccentColors()
        layoutBackdropLayers()
        CATransaction.commit()
    }

    func updateAccentColor(_ color: NSColor, animated: Bool) {
        self.accentColor = color.usingColorSpace(.sRGB) ?? color
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if animated {
            CATransaction.setAnimationDuration(0.35)
        }
        applyAccentColors()
        CATransaction.commit()
    }

    func apply(progress: Double, settled: Bool, reduceMotion: Bool) {
        lastProgress = progress
        lastSettled = settled
        lastReduceMotion = reduceMotion

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if reduceMotion {
            blurView.isHidden = true
            wavefrontPrimaryLayer.isHidden = true
            wavefrontEchoLayer.isHidden = true
            islandGlowLayer.isHidden = true

            curtainLayer.transform = CATransform3DIdentity
            curtainLayer.opacity = Float(min(max(progress, 0), 1))

            let auraAlpha = Float(min(max(progress, 0), 1) * 0.56)
            ambientTopLayer.opacity = auraAlpha
            ambientCenterLayer.opacity = auraAlpha
        } else {
            let showBlur = !settled && progress > 0.001
            blurView.isHidden = !showBlur
            if showBlur {
                blurView.alphaValue = StandbyWaveMath.blurAlpha(for: progress)
            }

            let cScale = settled ? 1.0 : CGFloat(StandbyWaveMath.curtainScale(for: progress))
            curtainLayer.transform = CATransform3DMakeScale(cScale, cScale, 1)
            curtainLayer.opacity = settled ? 1.0 : Float(StandbyWaveMath.curtainOpacity(for: progress))

            let auraAlpha = Float(StandbyWaveMath.ambientAuraOpacity(for: progress))
            ambientTopLayer.opacity = auraAlpha
            ambientCenterLayer.opacity = auraAlpha

            if settled {
                wavefrontPrimaryLayer.isHidden = true
                wavefrontEchoLayer.isHidden = true
                islandGlowLayer.isHidden = true
            } else {
                // Primary wavefront rides along the feathered frontier of the curtain (`0.78 / 0.89`)
                let waveScale = max(0.001, cScale * (0.78 / 0.89))
                let pAlpha = Float(StandbyWaveMath.wavefrontOpacity(for: progress))
                if pAlpha > 0.002 {
                    wavefrontPrimaryLayer.isHidden = false
                    wavefrontPrimaryLayer.opacity = pAlpha
                    var t = CATransform3DMakeScale(waveScale, waveScale, 1)
                    t = CATransform3DRotate(t, CGFloat(StandbyWaveMath.wavefrontRotationRadians(for: progress)), 0, 0, 1)
                    wavefrontPrimaryLayer.transform = t
                } else {
                    wavefrontPrimaryLayer.isHidden = true
                }

                // Echo ripple trails slightly behind (`0.72 / 0.86`)
                let echoScale = max(0.001, cScale * (0.72 / 0.86))
                let eAlpha = Float(StandbyWaveMath.echoOpacity(for: progress))
                if eAlpha > 0.002 {
                    wavefrontEchoLayer.isHidden = false
                    wavefrontEchoLayer.opacity = eAlpha
                    var t = CATransform3DMakeScale(echoScale, echoScale, 1)
                    t = CATransform3DRotate(t, CGFloat(StandbyWaveMath.echoRotationRadians(for: progress)), 0, 0, 1)
                    wavefrontEchoLayer.transform = t
                } else {
                    wavefrontEchoLayer.isHidden = true
                }

                let glowAlpha = Float(StandbyWaveMath.islandGlowOpacity(for: progress))
                if glowAlpha > 0.002 {
                    islandGlowLayer.isHidden = false
                    islandGlowLayer.opacity = glowAlpha
                } else {
                    islandGlowLayer.isHidden = true
                }
            }
        }

        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutBackdropLayers()
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
    }

    private func updateBackingScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        for layer in [
            canvasView.layer,
            curtainLayer,
            ambientCenterLayer,
            ambientTopLayer,
            wavefrontEchoLayer,
            echoMaskLayer,
            wavefrontPrimaryLayer,
            primaryMaskLayer,
            islandGlowLayer
        ] {
            layer?.contentsScale = scale
        }
    }

    private func layoutBackdropLayers() {
        blurView.frame = bounds
        canvasView.frame = bounds

        guard bounds.width > 0, bounds.height > 0 else { return }

        let radius = StandbyWaveMath.maxCurtainRadius(for: bounds.size, origin: islandOrigin)
        let diameter = radius * 2.0

        curtainLayer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        curtainLayer.position = islandOrigin

        ambientCenterLayer.frame = bounds
        ambientTopLayer.frame = bounds

        wavefrontPrimaryLayer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        wavefrontPrimaryLayer.position = islandOrigin
        primaryMaskLayer.frame = wavefrontPrimaryLayer.bounds

        wavefrontEchoLayer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        wavefrontEchoLayer.position = islandOrigin
        echoMaskLayer.frame = wavefrontEchoLayer.bounds

        islandGlowLayer.position = islandOrigin
        updateBackingScale()
    }

    private func applyAccentColors() {
        let srgb = accentColor.usingColorSpace(.sRGB) ?? accentColor
        let softAccent = srgb.blended(withFraction: 0.25, of: .white) ?? srgb
        let pearl = NSColor(srgbRed: 0.94, green: 0.96, blue: 1.0, alpha: 0.72)
        let softIndigo = NSColor(srgbRed: 0.48, green: 0.54, blue: 0.94, alpha: 0.52)
        let quietArc = srgb.withAlphaComponent(0.10)

        ambientTopLayer.colors = [
            srgb.withAlphaComponent(0.36).cgColor,
            srgb.withAlphaComponent(0.10).cgColor,
            NSColor.clear.cgColor
        ]
        ambientTopLayer.locations = [0.0, 0.55, 1.0]

        // Calibrated low-chroma Apple-style specular crest (no neon cyan)
        wavefrontPrimaryLayer.colors = [
            softAccent.withAlphaComponent(0.68).cgColor,
            pearl.cgColor,
            softIndigo.cgColor,
            quietArc.cgColor,
            softAccent.withAlphaComponent(0.68).cgColor
        ]
        wavefrontPrimaryLayer.locations = [0.0, 0.22, 0.46, 0.72, 1.0]

        wavefrontEchoLayer.colors = [
            srgb.withAlphaComponent(0.45).cgColor,
            NSColor(white: 1, alpha: 0.48).cgColor,
            softIndigo.withAlphaComponent(0.38).cgColor,
            srgb.withAlphaComponent(0.08).cgColor,
            srgb.withAlphaComponent(0.45).cgColor
        ]
        wavefrontEchoLayer.locations = [0.0, 0.28, 0.56, 0.80, 1.0]

        islandGlowLayer.colors = [
            pearl.withAlphaComponent(0.75).cgColor,
            softAccent.withAlphaComponent(0.45).cgColor,
            NSColor.clear.cgColor
        ]
        islandGlowLayer.locations = [0.0, 0.45, 1.0]
    }
}
