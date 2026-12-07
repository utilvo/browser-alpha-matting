# browser-alpha-matting (Haskell)

Pure Haskell 2010 implementation of deterministic alpha-matting kernels for 8-bit
unassociated RGBA buffers, foreground halo decontamination, morphological refinement,
Joint Bilateral alpha upsampling, enclosed-counter detection, and NEMA DICOM PS3.3
Section 10.7 anisotropic spatial calibration.

Depends only on GHC boot libraries (`base` and `array`), using unboxed `UArray` /
`STUArray` buffers for O(W*H) memory-efficient image processing with zero external
FFI or runtime dependencies.

## Module Architecture

| Module | Responsibilities |
|---|---|
| `Graphics.AlphaMatting` | Top-level umbrella module re-exporting the full API |
| `Graphics.AlphaMatting.Types` | Strict `RGB8`, `RGBA8`, `Lab`, `MattingConfig`, `BoundingBox`, `SpacingPair`, `AlphaMask`, `RGBAImage` |
| `Graphics.AlphaMatting.ColorKey` | IEC 61966-2-1 sRGB/linear transfer, CIE76 D65 `rgbToLab`, cubic Hermite & quintic smoothstep, BT.601 luma distance, `computePixelMatte`, `extractColorKeyAlpha`, `extractPerceptualLabAlpha`, `estimateBorderKey` |
| `Graphics.AlphaMatting.Decontamination` | Analytical single-pixel halo unmixing (`C = alpha * F + (1 - alpha) * B`), iterative 8-connected `decontaminateForegroundColors`, Porter-Duff `compositeOver`, `premultiplyRGBA` / `unpremultiplyRGBA` |
| `Graphics.AlphaMatting.Morphology` | Separable O(W*H) `shiftAlphaBoundary` (dilation/erosion), two-pass sliding-accumulator `featherAlphaSeparable`, `computeAlphaBoundingBox` |
| `Graphics.AlphaMatting.Upsample` | Half-pixel-aligned `upsampleAlphaBilinear` and Kopf et al. edge-preserving `upsampleAlphaJointBilateral` |
| `Graphics.AlphaMatting.HybridFusion` | Dual-engine `fuseHybridAlpha` and non-recursive BFS `detectEnclosedCounters` (e.g. letter counters inside `O`, `A`, `B`, `P`) |
| `Graphics.AlphaMatting.Calibration` | NEMA DICOM PS3.3 Section 10.7.1.3 anisotropic `calibratedDistanceMm`, `calibratedBoundingBoxMm`, `calibratedPolygonAreaMm2`, `calibratedAngleDeg` |

## Quick Example

```haskell
import Graphics.AlphaMatting

main :: IO ()
main = do
  let pxWhite = [255, 255, 255, 255]
      pxRed   = [220, 20, 20, 255]
  img <- either fail return $ mkRGBAImage 3 3 $ concat
    [ pxWhite, pxWhite, pxWhite
    , pxWhite, pxRed,   pxWhite
    , pxWhite, pxWhite, pxWhite
    ]
  let bgKey   = estimateBorderKey img
      mask    = extractPerceptualLabAlpha bgKey 12.0 8.0 img
      cleaned = decontaminateForegroundColors 3 img mask
      bbox    = computeAlphaBoundingBox 12 0.05 mask
  print (bgKey, bbox, pixelAt cleaned 1 1)
```

## Build & Test

```bash
cd haskell
cabal build
cabal test --test-show-details=direct
cabal haddock
```

## License

MIT License. See [LICENSE](LICENSE).
