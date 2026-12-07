-- |
-- Module      : Graphics.AlphaMatting.ColorKey
-- Description : sRGB/Lab color-space conversion, smoothstep ramps, and color-key alpha extraction
-- Copyright   : (c) 2026 Islam Ayoub
-- License     : MIT
-- Maintainer  : info@utilvo.com
-- Stability   : stable
-- Portability : Haskell2010
--
-- Deterministic 3D Euclidean sRGB, BT.601 luma-weighted, and CIE76 D65 L*a*b*
-- color-key alpha extraction with cubic Hermite and quintic smoothstep ramps.
module Graphics.AlphaMatting.ColorKey
  ( -- * Color space and perceptual distances
    srgbToLinear
  , linearToSrgb
  , rgbToLab
  , deltaE76
  , perceptualLumaDistance
    -- * Smoothstep ramps
  , hermiteSmoothstep
  , quinticSmoothstep
    -- * Single-pixel and full-image matte extraction
  , computePixelMatte
  , extractColorKeyAlpha
  , extractPerceptualLabAlpha
  , estimateBorderKey
  ) where

import Data.Array.Unboxed ((!), listArray)
import Data.List (sort)
import Data.Word (Word8)
import Graphics.AlphaMatting.Types
  ( AlphaMask (..)
  , Lab (..)
  , MattingConfig (..)
  , RGB8 (..)
  , RGBA8 (..)
  , RGBAImage (..)
  , clampDouble
  , pixelAt
  , roundWord8
  )

-- | Convert a normalized sRGB channel in @[0.0, 1.0]@ to linear light
-- according to IEC 61966-2-1.
srgbToLinear :: Double -> Double
srgbToLinear c =
  let u = clampDouble 0.0 1.0 c
   in if u > 0.04045
        then ((u + 0.055) / 1.055) ** 2.4
        else u / 12.92

-- | Convert a normalized linear-light channel in @[0.0, 1.0]@ to sRGB
-- according to IEC 61966-2-1.
linearToSrgb :: Double -> Double
linearToSrgb c =
  let u = clampDouble 0.0 1.0 c
   in if u > 0.0031308
        then 1.055 * (u ** (1.0 / 2.4)) - 0.055
        else 12.92 * u

-- | Convert an 8-bit sRGB color to CIE L*a*b* using the D65 reference illuminant.
rgbToLab :: RGB8 -> Lab
rgbToLab (RGB8 r g b) =
  let sr = srgbToLinear (fromIntegral r / 255.0)
      sg = srgbToLinear (fromIntegral g / 255.0)
      sb = srgbToLinear (fromIntegral b / 255.0)
      x  = (sr * 0.4124564 + sg * 0.3575761 + sb * 0.1804375) / 0.95047
      y  = (sr * 0.2126729 + sg * 0.7151522 + sb * 0.0721750) / 1.00000
      z  = (sr * 0.0193339 + sg * 0.1191920 + sb * 0.9503041) / 1.08883
      f t = if t > 0.008856 then t ** (1.0 / 3.0) else 7.787 * t + 16.0 / 116.0
      fx = f x
      fy = f y
      fz = f z
   in Lab (116.0 * fy - 16.0) (500.0 * (fx - fy)) (200.0 * (fy - fz))

-- | Compute CIE76 Euclidean Delta-E distance between two 'Lab' colors.
deltaE76 :: Lab -> Lab -> Double
deltaE76 (Lab l1 a1 b1) (Lab l2 a2 b2) =
  let dl = l1 - l2
      da = a1 - a2
      db = b1 - b2
   in sqrt (dl * dl + da * da + db * db)

-- | Evaluate C1-continuous cubic Hermite smoothstep @3t^2 - 2t^3@ across @[edge0, edge1]@.
hermiteSmoothstep :: Double -> Double -> Double -> Double
hermiteSmoothstep edge0 edge1 v =
  let spanW = max 1.0e-9 (edge1 - edge0)
      t     = clampDouble 0.0 1.0 ((v - edge0) / spanW)
   in t * t * (3.0 - 2.0 * t)

-- | Evaluate C2-continuous quintic smoothstep @6t^5 - 15t^4 + 10t^3@ across @[edge0, edge1]@.
quinticSmoothstep :: Double -> Double -> Double -> Double
quinticSmoothstep edge0 edge1 v =
  let spanW = max 1.0e-9 (edge1 - edge0)
      t     = clampDouble 0.0 1.0 ((v - edge0) / spanW)
   in t * t * t * (t * (t * 6.0 - 15.0) + 10.0)

-- | Compute BT.601 luma-weighted Euclidean distance between pixel RGB and background key.
perceptualLumaDistance :: RGB8 -> RGB8 -> Double
perceptualLumaDistance (RGB8 r g b) (RGB8 br bg bb) =
  let dr = fromIntegral r - fromIntegral br :: Double
      dg = fromIntegral g - fromIntegral bg :: Double
      db = fromIntegral b - fromIntegral bb :: Double
   in 1.65 * sqrt (0.30 * dr * dr + 0.59 * dg * dg + 0.11 * db * db)

-- | Compute continuous alpha in @[0.0, 1.0]@ and decontaminated foreground 'RGBA8'.
--
-- Along transition pixels (@0.03 < alpha < 0.98@), observed color
-- @C = alpha * F + (1 - alpha) * B@ is inverted with a stabilized denominator
-- (@max 0.18 alpha@) to suppress background fringe halos.
computePixelMatte :: MattingConfig -> RGB8 -> RGBA8 -> (Double, RGBA8)
computePixelMatte cfg bgKey@(RGB8 br bg bb) (RGBA8 r g b a) =
  let origA = fromIntegral a / 255.0
      dist  = perceptualLumaDistance (RGB8 r g b) bgKey
      tol   = max 0.0 (mcTolerance cfg)
      soft  = max 1.0e-9 (mcSoftness cfg)
      decon = clampDouble 0.0 1.0 (mcDeconStrength cfg)
      rawA
        | dist <= tol        = 0.0
        | dist < tol + soft  = hermiteSmoothstep tol (tol + soft) dist
        | otherwise          = 1.0
      alpha = rawA * origA
      aWord = roundWord8 (alpha * 255.0)
      unmix :: Word8 -> Word8 -> Word8
      unmix ch bgCh =
        let safeA = max 0.18 alpha
            cf    = fromIntegral ch :: Double
            bcf   = fromIntegral bgCh :: Double
            u     = (cf - (1.0 - alpha) * bcf) / safeA
            mixed = cf + (u - cf) * decon
         in roundWord8 mixed
   in if alpha > 0.03 && alpha < 0.98 && decon > 0.0
        then (alpha, RGBA8 (unmix r br) (unmix g bg) (unmix b bb) aWord)
        else (alpha, RGBA8 r g b aWord)

-- | Extract an 8-bit 'AlphaMask' using 3D Euclidean sRGB distance from @keyRgb@.
--
-- Pixels within @tolerance@ map to @0@; pixels beyond @tolerance + softness@ retain
-- their source alpha; intermediate pixels ramp linearly across the transition band.
extractColorKeyAlpha :: RGB8 -> Double -> Double -> RGBAImage -> AlphaMask
extractColorKeyAlpha (RGB8 kr kg kb) rawTol rawSoft (RGBAImage w h arr) =
  let tol     = max 0.0 rawTol
      soft    = max 1.0 rawSoft
      innerSq = tol * tol
      outer   = tol + soft
      outerSq = outer * outer
      invRamp = 1.0 / soft
      total   = w * h
      krD     = fromIntegral kr :: Double
      kgD     = fromIntegral kg :: Double
      kbD     = fromIntegral kb :: Double
      pixelAlpha :: Int -> Word8
      pixelAlpha i =
        let p    = i * 4
            srcA = arr ! (p + 3)
         in if srcA == 0
              then 0
              else
                let dr     = fromIntegral (arr ! p) - krD
                    dg     = fromIntegral (arr ! (p + 1)) - kgD
                    db     = fromIntegral (arr ! (p + 2)) - kbD
                    distSq = dr * dr + dg * dg + db * db
                 in if distSq <= innerSq
                      then 0
                      else if distSq >= outerSq
                        then srcA
                        else
                          let t = clampDouble 0.0 1.0 ((sqrt distSq - tol) * invRamp)
                           in roundWord8 (fromIntegral srcA * t)
   in AlphaMask w h (listArray (0, total - 1) [pixelAlpha i | i <- [0 .. total - 1]])

-- | Extract an 8-bit 'AlphaMask' using perceptual CIE76 Delta-E distance in L*a*b* space.
--
-- Handles unevenly lit paper scans and shadowed studio backdrops better than Euclidean sRGB.
extractPerceptualLabAlpha :: RGB8 -> Double -> Double -> RGBAImage -> AlphaMask
extractPerceptualLabAlpha keyRgb rawTol rawSoft (RGBAImage w h arr) =
  let keyLab = rgbToLab keyRgb
      tol    = max 0.0 rawTol
      soft   = max 0.5 rawSoft
      total  = w * h
      pixelAlpha :: Int -> Word8
      pixelAlpha i =
        let p    = i * 4
            srcA = arr ! (p + 3)
         in if srcA == 0
              then 0
              else
                let pxLab = rgbToLab (RGB8 (arr ! p) (arr ! (p + 1)) (arr ! (p + 2)))
                    dE    = deltaE76 pxLab keyLab
                 in if dE <= tol
                      then 0
                      else if dE >= tol + soft
                        then srcA
                        else roundWord8 (fromIntegral srcA * ((dE - tol) / soft))
   in AlphaMask w h (listArray (0, total - 1) [pixelAlpha i | i <- [0 .. total - 1]])

-- | Estimate the backdrop 'RGB8' key by taking the per-channel median of all perimeter pixels.
estimateBorderKey :: RGBAImage -> RGB8
estimateBorderKey img@(RGBAImage w h _) =
  let topRow    = [pixelAt img x 0 | x <- [0 .. w - 1]]
      bottomRow = if h > 1 then [pixelAt img x (h - 1) | x <- [0 .. w - 1]] else []
      leftCol   = if h > 2 then [pixelAt img 0 y | y <- [1 .. h - 2]] else []
      rightCol  = if w > 1 && h > 2 then [pixelAt img (w - 1) y | y <- [1 .. h - 2]] else []
      border    = topRow ++ bottomRow ++ leftCol ++ rightCol
      rs        = [r | RGBA8 r _ _ _ <- border]
      gs        = [g | RGBA8 _ g _ _ <- border]
      bs        = [b | RGBA8 _ _ b _ <- border]
   in RGB8 (medianWord8 rs) (medianWord8 gs) (medianWord8 bs)

-- | Total median over a list of 'Word8' samples (returns @0@ on empty input).
medianWord8 :: [Word8] -> Word8
medianWord8 [] = 0
medianWord8 xs =
  let sorted = sort xs
      n      = length sorted
      mid    = n `div` 2
   in case drop mid sorted of
        (v : _) -> v
        []      -> 0
