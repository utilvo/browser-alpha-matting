-- |
-- Module      : Graphics.AlphaMatting
-- Description : Pure Haskell alpha matting, halo decontamination, and DICOM PS3.3 calibration
-- Copyright   : (c) 2026 Islam Ayoub
-- License     : MIT
-- Maintainer  : info@utilvo.com
-- Stability   : stable
-- Portability : Haskell2010
--
-- Top-level umbrella module re-exporting all deterministic alpha-matting,
-- foreground color decontamination, morphological refinement, edge-preserving
-- upsampling, dual-engine fusion, and NEMA DICOM PS3.3 Section 10.7 metric
-- geometry functions from the @browser-alpha-matting@ package.
module Graphics.AlphaMatting
  ( -- * Core types and buffers
    module Graphics.AlphaMatting.Types
    -- * Color space, smoothstep ramps, and color-key extraction
  , module Graphics.AlphaMatting.ColorKey
    -- * Foreground decontamination and Porter-Duff compositing
  , module Graphics.AlphaMatting.Decontamination
    -- * Morphological shift, tent feathering, and bounding boxes
  , module Graphics.AlphaMatting.Morphology
    -- * Bilinear and Joint Bilateral alpha upsampling
  , module Graphics.AlphaMatting.Upsample
    -- * Hybrid mask fusion and enclosed-counter detection
  , module Graphics.AlphaMatting.HybridFusion
    -- * NEMA DICOM PS3.3 Section 10.7 spatial pixel calibration
  , module Graphics.AlphaMatting.Calibration
  ) where

import Graphics.AlphaMatting.Calibration
import Graphics.AlphaMatting.ColorKey
import Graphics.AlphaMatting.Decontamination
import Graphics.AlphaMatting.HybridFusion
import Graphics.AlphaMatting.Morphology
import Graphics.AlphaMatting.Types
import Graphics.AlphaMatting.Upsample
