import simd

/// What the 3D figure is made of and how it's lit. Part of the theme; also used by Tools/figure.
struct FigureLook: Equatable {
    /// Linear 0…1 RGB.
    var body: SIMD3<Float>
    /// Working muscles.
    var accent: SIMD3<Float>
    var metal: SIMD3<Float>
    var rubber: SIMD3<Float>
    var pad: SIMD3<Float>
    var floor: SIMD3<Float>
    var bodyRoughness: Float
    /// Light strengths in lumens: main, behind, side, all round.
    var key: Float, rim: Float, fill: Float, ambient: Float
    var shadow: Float

    static let light = FigureLook(body: [0.80, 0.80, 0.81], accent: [1.0, 0.27, 0.05], metal: [0.20, 0.20, 0.22], rubber: [0.16, 0.16, 0.18], pad: [0.55, 0.55, 0.58], floor: [0.97, 0.97, 0.98],
                                  bodyRoughness: 0.62, key: 560, rim: 150, fill: 90, ambient: 330, shadow: 0.28)
    static let dark = FigureLook(body: [0.46, 0.46, 0.48], accent: [1.0, 0.30, 0.07], metal: [0.62, 0.62, 0.65], rubber: [0.26, 0.26, 0.28], pad: [0.20, 0.20, 0.22], floor: [0.12, 0.12, 0.13],
                                 bodyRoughness: 0.62, key: 800, rim: 420, fill: 130, ambient: 230, shadow: 0.55)
}
