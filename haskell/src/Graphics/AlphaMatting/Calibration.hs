-- |
-- Module      : Graphics.AlphaMatting.Calibration
-- Description : NEMA DICOM PS3.3 Section 10.7 anisotropic pixel-spacing metric geometry
-- Copyright   : (c) 2026 Islam Ayoub
-- License     : MIT
-- Maintainer  : info@utilvo.com
-- Stability   : stable
-- Portability : Haskell2010
--
-- Physical metric geometry for images with isotropic or anisotropic pixel spacing
-- following NEMA DICOM PS3.3 Section 10.7.1.3 (@Pixel Spacing (0028,0030)@).
module Graphics.AlphaMatting.Calibration
  ( calibratedDistanceMm
  , calibratedBoundingBoxMm
  , calibratedPolygonAreaMm2
  , calibratedAngleDeg
  ) where

import Graphics.AlphaMatting.Types
  ( BoundingBox (..)
  , SpacingPair (..)
  , clampDouble
  )

-- | Compute calibrated physical Euclidean distance (mm) between two @(col, row)@
-- pixel-center coordinates under a DICOM PS3.3 Section 10.7.1.3 'SpacingPair'.
calibratedDistanceMm :: SpacingPair -> (Double, Double) -> (Double, Double) -> Double
calibratedDistanceMm sp (c1, r1) (c2, r2) =
  let dx = (c2 - c1) * spColSpacing sp
      dy = (r2 - r1) * spRowSpacing sp
   in sqrt (dx * dx + dy * dy)

-- | Compute physical @(widthMm, heightMm)@ of a pixel 'BoundingBox'.
-- Returns @(0.0, 0.0)@ when the bounding box is empty.
calibratedBoundingBoxMm :: SpacingPair -> BoundingBox -> (Double, Double)
calibratedBoundingBoxMm sp bb
  | bbIsEmpty bb = (0.0, 0.0)
  | otherwise    =
      ( fromIntegral (bbWidth bb)  * abs (spColSpacing sp)
      , fromIntegral (bbHeight bb) * abs (spRowSpacing sp)
      )

-- | Compute calibrated physical area (mm^2) of a simple closed polygon specified by
-- @(col, row)@ vertex coordinates using the Shoelace formula in metric space.
-- Returns @0.0@ for fewer than 3 vertices.
calibratedPolygonAreaMm2 :: SpacingPair -> [(Double, Double)] -> Double
calibratedPolygonAreaMm2 sp pts =
  case pts of
    (p0 : _ : _ : _) ->
      let scaled   = [(c * spColSpacing sp, r * spRowSpacing sp) | (c, r) <- pts]
          firstPt  = (fst p0 * spColSpacing sp, snd p0 * spRowSpacing sp)
          pairs    = zip scaled (drop 1 scaled ++ [firstPt])
          signed2x = sum [x1 * y2 - x2 * y1 | ((x1, y1), (x2, y2)) <- pairs]
       in abs signed2x * 0.5
    _ -> 0.0

-- | Compute the physical angle (in degrees, @[0.0, 180.0]@) formed at vertex @b@
-- by segments @b -> a@ and @b -> c@ in anisotropic calibrated metric space.
-- Returns @Nothing@ if either segment has zero physical length.
calibratedAngleDeg :: SpacingPair -> (Double, Double) -> (Double, Double) -> (Double, Double) -> Maybe Double
calibratedAngleDeg sp (ac, ar) (bc, br) (cc, cr) =
  let v1x  = (ac - bc) * spColSpacing sp
      v1y  = (ar - br) * spRowSpacing sp
      v2x  = (cc - bc) * spColSpacing sp
      v2y  = (cr - br) * spRowSpacing sp
      len1 = sqrt (v1x * v1x + v1y * v1y)
      len2 = sqrt (v2x * v2x + v2y * v2y)
   in if len1 <= 1.0e-12 || len2 <= 1.0e-12
        then Nothing
        else
          let cosTheta = clampDouble (-1.0) 1.0 ((v1x * v2x + v1y * v2y) / (len1 * len2))
           in Just (acos cosTheta * (180.0 / pi))
