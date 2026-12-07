module Main (main) where

import Control.Monad (unless)
import Data.Word (Word8)
import Graphics.AlphaMatting
import System.Exit (exitFailure)

assertBool :: String -> Bool -> IO ()
assertBool label cond = do
  putStrLn ((if cond then "[PASS] " else "[FAIL] ") ++ label)
  unless cond exitFailure

assertApprox :: String -> Double -> Double -> Double -> IO ()
assertApprox label eps expected actual =
  assertBool
    (label ++ " (expected " ++ show expected ++ " +/- " ++ show eps ++ ", got " ++ show actual ++ ")")
    (abs (expected - actual) <= eps)

assertEq :: (Eq a, Show a) => String -> a -> a -> IO ()
assertEq label expected actual =
  assertBool
    (label ++ " (expected " ++ show expected ++ ", got " ++ show actual ++ ")")
    (expected == actual)

main :: IO ()
main = do
  putStrLn "Running browser-alpha-matting Haskell test suite..."

  -- 1. Smart constructors and clamping
  assertBool "mkAlphaMask rejects non-positive dimensions" (isLeft (mkAlphaMask 0 4 []))
  assertBool "mkAlphaMask rejects length mismatch" (isLeft (mkAlphaMask 2 2 [0, 0, 0]))
  assertBool "mkRGBAImage rejects length mismatch" (isLeft (mkRGBAImage 2 2 [0, 0, 0, 0]))
  assertEq "roundWord8 handles NaN safely" (0 :: Word8) (roundWord8 (0.0 / 0.0))
  assertEq "roundWord8 clamps above 255" (255 :: Word8) (roundWord8 310.4)
  assertEq "roundWord8 clamps below 0" (0 :: Word8) (roundWord8 (-12.7))

  -- 2. sRGB <-> Linear and CIE76 Lab D65
  assertApprox "srgbToLinear(0) = 0" 1.0e-9 0.0 (srgbToLinear 0.0)
  assertApprox "srgbToLinear(1) = 1" 1.0e-9 1.0 (srgbToLinear 1.0)
  assertApprox "linearToSrgb(srgbToLinear(0.5)) = 0.5" 1.0e-6 0.5 (linearToSrgb (srgbToLinear 0.5))
  let Lab lBlk _ _ = rgbToLab (RGB8 0 0 0)
      Lab lWht aWht bWht = rgbToLab (RGB8 255 255 255)
  assertApprox "rgbToLab black L* = 0" 1.0e-3 0.0 lBlk
  assertApprox "rgbToLab white L* = 100" 1.0e-3 100.0 lWht
  assertApprox "rgbToLab white a* ~ 0" 1.0e-2 0.0 aWht
  assertApprox "rgbToLab white b* ~ 0" 1.0e-2 0.0 bWht
  assertBool "deltaE76 black vs white > 99" (deltaE76 (rgbToLab (RGB8 0 0 0)) (rgbToLab (RGB8 255 255 255)) > 99.0)

  -- 3. Hermite and Quintic smoothstep
  assertApprox "hermiteSmoothstep(10, 20, 10) = 0" 1.0e-9 0.0 (hermiteSmoothstep 10.0 20.0 10.0)
  assertApprox "hermiteSmoothstep(10, 20, 15) = 0.5" 1.0e-9 0.5 (hermiteSmoothstep 10.0 20.0 15.0)
  assertApprox "hermiteSmoothstep(10, 20, 20) = 1" 1.0e-9 1.0 (hermiteSmoothstep 10.0 20.0 20.0)
  assertApprox "quinticSmoothstep(0, 1, 0.5) = 0.5" 1.0e-9 0.5 (quinticSmoothstep 0.0 1.0 0.5)
  assertBool "quinticSmoothstep monotonic" (quinticSmoothstep 0.0 1.0 0.25 < quinticSmoothstep 0.0 1.0 0.75)

  -- 4. Single-pixel matte and halo decontamination
  let (bgAlpha, RGBA8 _ _ _ bgAWord) = computePixelMatte defaultMattingConfig (RGB8 255 255 255) (RGBA8 255 255 255 255)
      (fgAlpha, RGBA8 fr fg fb fgAWord) = computePixelMatte defaultMattingConfig (RGB8 255 255 255) (RGBA8 10 20 200 255)
      RGB8 dr dg db = decontaminatePixel 0.5 1.0 (RGB8 255 255 255) (RGB8 228 128 128)
  assertApprox "pure backdrop pixel alpha = 0" 1.0e-9 0.0 bgAlpha
  assertEq "pure backdrop pixel Word8 alpha = 0" (0 :: Word8) bgAWord
  assertApprox "saturated foreground pixel alpha = 1" 1.0e-9 1.0 fgAlpha
  assertEq "saturated foreground pixel preserves RGB" (10, 20, 200, 255) (fr, fg, fb, fgAWord)
  assertBool "analytical decontamination restores red channel & suppresses white halo" (dr > 195 && dg < 10 && db < 10)

  -- 5. Full-image RGB & CIE76 Lab color-key extraction + border key estimation
  let pxWhite = [255, 255, 255, 255]
      pxRed   = [220, 20, 20, 255]
      img3x3Bytes = concat
        [ pxWhite, pxWhite, pxWhite
        , pxWhite, pxRed,   pxWhite
        , pxWhite, pxWhite, pxWhite
        ]
  img3x3 <- either fail return (mkRGBAImage 3 3 img3x3Bytes)
  assertEq "estimateBorderKey detects white perimeter" (RGB8 255 255 255) (estimateBorderKey img3x3)
  let rgbMask = extractColorKeyAlpha (RGB8 255 255 255) 30.0 18.0 img3x3
      labMask = extractPerceptualLabAlpha (RGB8 255 255 255) 12.0 8.0 img3x3
  assertEq "extractColorKeyAlpha clears corner backdrop" (0 :: Word8) (alphaAt rgbMask 0 0)
  assertEq "extractColorKeyAlpha preserves center subject" (255 :: Word8) (alphaAt rgbMask 1 1)
  assertEq "extractPerceptualLabAlpha clears corner backdrop" (0 :: Word8) (alphaAt labMask 0 0)
  assertEq "extractPerceptualLabAlpha preserves center subject" (255 :: Word8) (alphaAt labMask 1 1)

  -- 6. Iterative 8-connected foreground decontamination & compositing
  let fringePx  = [230, 140, 140, 255]
      deconImgBytes = concat
        [ pxRed, fringePx
        , pxRed, pxWhite
        ]
  deconImg  <- either fail return (mkRGBAImage 2 2 deconImgBytes)
  deconMask <- either fail return (mkAlphaMask 2 2 [255, 128, 255, 0])
  let cleaned = decontaminateForegroundColors 3 deconImg deconMask
      RGBA8 cr cg cb ca = pixelAt cleaned 1 0
  assertEq "decontaminated fringe preserves alpha" (128 :: Word8) ca
  assertBool "decontaminated fringe pulls green/blue down toward solid red neighbor" (cg < 100 && cb < 100 && cr > 215)

  let compTransparent = compositeOver Nothing cleaned deconMask
      compBlue        = compositeOver (Just (RGB8 0 0 255)) cleaned deconMask
  assertEq "compositeOver Nothing zeroes RGB on transparent pixel" (RGBA8 0 0 0 0) (pixelAt compTransparent 1 1)
  assertEq "compositeOver solid blue fills transparent pixel" (RGBA8 0 0 255 255) (pixelAt compBlue 1 1)
  assertEq "unpremultiply(premultiply(px)) recovers opaque pixel"
    (RGBA8 180 90 45 255)
    (unpremultiplyRGBA (premultiplyRGBA (RGBA8 180 90 45 255)))
  assertEq "unpremultiply transparent returns zero" (RGBA8 0 0 0 0) (unpremultiplyRGBA (RGBA8 10 20 30 0))

  -- 7. Separable morphology, tent feathering, and bounding box
  let dil = shiftAlphaBoundary 1 rgbMask
      ero = shiftAlphaBoundary (-1) dil
  assertEq "dilation expands center pixel into (0,0)" (255 :: Word8) (alphaAt dil 0 0)
  assertEq "erosion shrinks full 3x3 mask back to 255 at center" (255 :: Word8) (alphaAt ero 1 1)
  let feathered = featherAlphaSeparable 1 rgbMask
  assertBool "featherAlphaSeparable softens sharp peak" (alphaAt feathered 1 1 < 255 && alphaAt feathered 0 1 > 0)
  let bb = computeAlphaBoundingBox 12 0.0 rgbMask
  assertEq "computeAlphaBoundingBox locates center pixel" (BoundingBox 1 1 1 1 False) bb

  -- 8. Bilinear and Joint Bilateral upsampling
  proxy2x2 <- either fail return (mkAlphaMask 2 2 [0, 255, 0, 255])
  let up4x4 = upsampleAlphaBilinear 4 4 proxy2x2
  assertEq "upsampleAlphaBilinear preserves left column background" (0 :: Word8) (alphaAt up4x4 0 0)
  assertEq "upsampleAlphaBilinear preserves right column foreground" (255 :: Word8) (alphaAt up4x4 3 3)
  guide4x4 <- either fail return $ mkRGBAImage 4 4 $ concat
    [ if x < 2 then pxWhite else pxRed
    | _ <- [0 .. 3 :: Int]
    , x <- [0 .. 3 :: Int]
    ]
  let jbu = upsampleAlphaJointBilateral 28.0 proxy2x2 guide4x4
  assertBool "upsampleAlphaJointBilateral snaps left edge toward white backdrop" (alphaAt jbu 1 1 < 90)
  assertBool "upsampleAlphaJointBilateral snaps right edge toward red subject" (alphaAt jbu 2 1 > 165)

  -- 9. Hybrid fusion and BFS enclosed-counter detection (5x5 letter 'O')
  ringMask <- either fail return $ mkAlphaMask 5 5
    [ 0,   0,   0,   0,   0
    , 0, 255, 255, 255,   0
    , 0, 255,   0, 255,   0
    , 0, 255, 255, 255,   0
    , 0,   0,   0,   0,   0
    ]
  let counters = detectEnclosedCounters 32 ringMask
  assertEq "detectEnclosedCounters marks enclosed center hole = 255" (255 :: Word8) (alphaAt counters 2 2)
  assertEq "detectEnclosedCounters keeps exterior border = 0" (0 :: Word8) (alphaAt counters 0 0)
  neuralFull <- either fail return (mkAlphaMask 5 5 (replicate 25 255))
  fused <- either fail return (fuseHybridAlpha NeuralWithCounters 200 neuralFull ringMask)
  assertEq "fuseHybridAlpha NeuralWithCounters carves enclosed counter" (0 :: Word8) (alphaAt fused 2 2)
  assertEq "fuseHybridAlpha NeuralWithCounters preserves ring body" (255 :: Word8) (alphaAt fused 1 1)

  -- 10. NEMA DICOM PS3.3 Section 10.7 anisotropic calibration
  let sp = SpacingPair { spRowSpacing = 0.5, spColSpacing = 0.25 }
  -- 12 cols * 0.25 mm = 3.0 mm; 8 rows * 0.5 mm = 4.0 mm => 5.0 mm hypotenuse
  assertApprox "calibratedDistanceMm anisotropic 3-4-5 triangle" 1.0e-9 5.0
    (calibratedDistanceMm sp (0.0, 0.0) (12.0, 8.0))
  assertEq "calibratedBoundingBoxMm anisotropic box" (3.0, 4.0)
    (calibratedBoundingBoxMm sp (BoundingBox 0 0 12 8 False))
  assertApprox "calibratedPolygonAreaMm2 anisotropic 3mm x 4mm rectangle = 12 mm^2" 1.0e-9 12.0
    (calibratedPolygonAreaMm2 sp [(0.0, 0.0), (12.0, 0.0), (12.0, 8.0), (0.0, 8.0)])
  case calibratedAngleDeg sp (12.0, 0.0) (0.0, 0.0) (0.0, 8.0) of
    Just deg -> assertApprox "calibratedAngleDeg right angle = 90 deg" 1.0e-9 90.0 deg
    Nothing  -> assertBool "calibratedAngleDeg should return Just 90" False

  putStrLn "All browser-alpha-matting Haskell tests passed."

isLeft :: Either a b -> Bool
isLeft (Left _)  = True
isLeft (Right _) = False
