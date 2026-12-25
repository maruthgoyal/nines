import simd

/// What the 3D figure is made of and how it's lit. Part of the theme; also used by Tools/figure.
/// The figure is always near black with white joints, on a stage of cloth.
struct FigureLook: Equatable {
    /// sRGB, 0…1.
    var body: SIMD3<Float> = [0.071, 0.043, 0.059]
    /// Bars, bells and frames: dark too, but they catch more light.
    var metal: SIMD3<Float> = [0.24, 0.21, 0.23]
    var rubber: SIMD3<Float> = [0.10, 0.07, 0.085]
    /// Benches, steps and mats: the stage cloth, darker.
    var pad: SIMD3<Float>
    /// Walls and counters. They stand in the shade, so they need a lighter cloth to look like the mat.
    var wall: SIMD3<Float>
    var floor: SIMD3<Float>
    /// Resistance bands: pale, so they show on the stage and against the body.
    var band: SIMD3<Float>
    var roughness: Float = 0.7
    /// Light strengths in lumens: main, behind, side, all round.
    var key: Float = 900, rim: Float = 700, fill: Float = 260, ambient: Float = 420
    var shadow: Float = 0.32

    init(stage: SIMD3<Float>) {
        pad = stage * 0.55
        wall = stage * 0.95
        floor = stage * 0.78
        band = stage * 0.35 + 0.6
    }
}
