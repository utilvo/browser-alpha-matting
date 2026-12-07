-- |
-- Module      : Graphics.AlphaMatting.Upsample
-- Description : Bilinear and Kopf et al. edge-preserving Joint Bilateral alpha upsampling
-- Copyright   : (c) 2026 Islam Ayoub
-- License     : MIT
-- Maintainer  : info@utilvo.com
-- Stability   : stable
-- Portability : Haskell2010
--
-- Half-pixel-aligned bilinear proxy-mask upsampling and edge-preserving Joint
-- Bilateral Upsampling (Kopf et al.) guided by a native-resolution RGBA image.
module Graphics.AlphaMatting.Upsample
  ( upsampleAlphaBilinear
  , upsampleAlphaJointBilateral
  ) where

import Data.Array.Unboxed ((!), listArray)
import Data.Word (Word8)
import Graphics.AlphaMatting.Types
  ( AlphaMask (..)
  , RGBAImage (..)
  , clampInt
  , roundWord8
  )

-- | Bilinearly upsample a low-resolution proxy 'AlphaMask' to @(targetW, targetH)@
-- using half-pixel-centered coordinate mapping.
upsampleAlphaBilinear :: Int -> Int -> AlphaMask -> AlphaMask
upsampleAlphaBilinear targetW targetH proxy@(AlphaMask proxyW proxyH pArr)
  | targetW <= 0 || targetH <= 0 = proxy
  | proxyW == targetW && proxyH == targetH = proxy
  | otherwise =
      let scaleX = fromIntegral proxyW / fromIntegral targetW :: Double
          scaleY = fromIntegral proxyH / fromIntegral targetH :: Double
          maxX   = proxyW - 1
          maxY   = proxyH - 1
          total  = targetW * targetH
          sampleAt :: Int -> Int -> Word8
          sampleAt x y =
            let gy    = (fromIntegral y + 0.5) * scaleY - 0.5
                y0    = clampInt 0 maxY (floor gy)
                y1    = min maxY (y0 + 1)
                wy    = if gy < 0.0 || gy > fromIntegral maxY then 0.0 else gy - fromIntegral y0
                invWy = 1.0 - wy
                gx    = (fromIntegral x + 0.5) * scaleX - 0.5
                x0    = clampInt 0 maxX (floor gx)
                x1    = min maxX (x0 + 1)
                wx    = if gx < 0.0 || gx > fromIntegral maxX then 0.0 else gx - fromIntegral x0
                invWx = 1.0 - wx
                row0  = y0 * proxyW
                row1  = y1 * proxyW
                topV  = fromIntegral (pArr ! (row0 + x0)) * invWx + fromIntegral (pArr ! (row0 + x1)) * wx
                botV  = fromIntegral (pArr ! (row1 + x0)) * invWx + fromIntegral (pArr ! (row1 + x1)) * wx
             in roundWord8 (topV * invWy + botV * wy)
          vals = [sampleAt x y | y <- [0 .. targetH - 1], x <- [0 .. targetW - 1]]
       in AlphaMask targetW targetH (listArray (0, total - 1) vals)

-- | Edge-preserving Joint Bilateral Upsampling (Kopf et al.).
--
-- Uses the native high-resolution 'RGBAImage' guide to snap coarse proxy alpha
-- boundaries onto crisp RGB edges, refining only uncertain transition pixels
-- (@8 < alpha < 247@) so flat interior and exterior regions remain O(1).
upsampleAlphaJointBilateral :: Double -> AlphaMask -> RGBAImage -> AlphaMask
upsampleAlphaJointBilateral rawSigma proxy@(AlphaMask proxyW proxyH pArr) (RGBAImage targetW targetH gArr) =
  let AlphaMask _ _ baseArr = upsampleAlphaBilinear targetW targetH proxy
      sigmaColor            = max 1.0 rawSigma
      invTwoSigmaSq         = 1.0 / (2.0 * sigmaColor * sigmaColor)
      scaleX                = fromIntegral proxyW / fromIntegral targetW :: Double
      scaleY                = fromIntegral proxyH / fromIntegral targetH :: Double
      maxPX                 = proxyW - 1
      maxPY                 = proxyH - 1
      total                 = targetW * targetH

      refinePixel :: Int -> Int -> Word8
      refinePixel x y =
        let idx   = y * targetW + x
            initA = baseArr ! idx
         in if initA <= 8 || initA >= 247
              then initA
              else
                let p        = idx * 4
                    gr       = fromIntegral (gArr ! p) :: Double
                    gg       = fromIntegral (gArr ! (p + 1)) :: Double
                    gb       = fromIntegral (gArr ! (p + 2)) :: Double
                    pxCenter = clampInt 0 maxPX (round ((fromIntegral x + 0.5) * scaleX - 0.5))
                    pyCenter = clampInt 0 maxPY (round ((fromIntegral y + 0.5) * scaleY - 0.5))
                    terms    =
                      [ let py       = clampInt 0 maxPY (pyCenter + dy)
                            px       = clampInt 0 maxPX (pxCenter + dx)
                            gySample = clampInt 0 (targetH - 1) (round ((fromIntegral py + 0.5) / scaleY - 0.5))
                            gxSample = clampInt 0 (targetW - 1) (round ((fromIntegral px + 0.5) / scaleX - 0.5))
                            sp       = (gySample * targetW + gxSample) * 4
                            dr       = gr - fromIntegral (gArr ! sp)
                            dg       = gg - fromIntegral (gArr ! (sp + 1))
                            db       = gb - fromIntegral (gArr ! (sp + 2))
                            rangeW   = exp (negate ((dr * dr + dg * dg + db * db) * invTwoSigmaSq))
                            spatialW
                              | dx == 0 && dy == 0 = 1.0 :: Double
                              | dx == 0 || dy == 0 = 0.6
                              | otherwise          = 0.36
                            w        = rangeW * spatialW
                            pAlpha   = fromIntegral (pArr ! (py * proxyW + px)) :: Double
                         in (pAlpha * w, w)
                      | dy <- [-1 .. 1 :: Int]
                      , dx <- [-1 .. 1 :: Int]
                      ]
                    (wSum, wTot) = foldl (\(accS, accW) (s, wt) -> (accS + s, accW + wt)) (0.0, 0.0) terms
                 in if wTot > 0.0 then roundWord8 (wSum / wTot) else initA

      vals = [refinePixel x y | y <- [0 .. targetH - 1], x <- [0 .. targetW - 1]]
   in AlphaMask targetW targetH (listArray (0, total - 1) vals)
