# Revision history for browser-alpha-matting

## 0.1.0.0 -- 2026-12-07

* Initial pure Haskell 2010 release with unboxed array image/mask buffers:
  * `Graphics.AlphaMatting.Types`: strict pixel types, `RGBAImage`, `AlphaMask`,
    `MattingConfig`, `BoundingBox`, and `SpacingPair`.
  * `Graphics.AlphaMatting.ColorKey`: sRGB/linear transfer, CIE76 D65 L*a*b*
    conversion, cubic Hermite and quintic smoothstep ramps, single-pixel matte
    computation, border key estimation, and full-image RGB/Lab alpha extraction.
  * `Graphics.AlphaMatting.Decontamination`: stabilized single-pixel halo
    unmixing, iterative 8-connected foreground decontamination, Porter-Duff
    `over` compositing, and alpha premultiplication/unpremultiplication.
  * `Graphics.AlphaMatting.Morphology`: separable O(W*H) morphological boundary
    shift, two-pass sliding-accumulator tent feathering, and subject bounding box.
  * `Graphics.AlphaMatting.Upsample`: half-pixel-aligned bilinear and Kopf et al.
    edge-preserving Joint Bilateral alpha upsampling.
  * `Graphics.AlphaMatting.HybridFusion`: dual-engine mask fusion and BFS
    enclosed-counter detection.
  * `Graphics.AlphaMatting.Calibration`: NEMA DICOM PS3.3 Section 10.7
    anisotropic pixel-spacing distance, bounding box, polygon area, and angle
    measurements.
  * Comprehensive deterministic test suite (`browser-alpha-matting-test`).
