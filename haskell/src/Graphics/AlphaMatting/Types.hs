-- |
-- Module      : Graphics.AlphaMatting.Types
-- Description : Core strict pixel, image, mask, configuration, and metric types
-- Copyright   : (c) 2026 Islam Ayoub
-- License     : MIT
-- Maintainer  : info@utilvo.com
-- Stability   : stable
-- Portability : Haskell2010
--
-- Core strict data types and unboxed 2D buffer representations shared across
-- the @browser-alpha-matting@ library.
module Graphics.AlphaMatting.Types
  ( -- * Color and pixel types
    RGB8 (..)
  , RGBA8 (..)
  , Lab (..)
    -- * Configuration and geometric types
  , MattingConfig (..)
  , defaultMattingConfig
  , BoundingBox (..)
  , SpacingPair (..)
    -- * Unboxed 2D image and mask buffers
  , AlphaMask (..)
  , RGBAImage (..)
  , mkAlphaMask
  , mkRGBAImage
  , alphaAt
  , pixelAt
    -- * Numeric helpers
  , clampDouble
  , clampInt
  , roundWord8
  ) where

import Data.Array.Unboxed (UArray, (!), listArray)
import Data.Word (Word8)

-- | 8-bit sRGB color triple used for background key estimation and compositing.
data RGB8 = RGB8 !Word8 !Word8 !Word8
  deriving (Eq, Show)

-- | 8-bit unassociated (straight) RGBA pixel tuple.
data RGBA8 = RGBA8 !Word8 !Word8 !Word8 !Word8
  deriving (Eq, Show)

-- | Perceptual CIE L*a*b* color triple (D65 reference white).
data Lab = Lab !Double !Double !Double
  deriving (Eq, Show)

-- | Parameters controlling soft-ramp alpha matting and boundary halo unmixing.
data MattingConfig = MattingConfig
  { mcTolerance     :: !Double -- ^ Inner distance threshold mapped to alpha = 0
  , mcSoftness      :: !Double -- ^ Transition ramp width over which smoothstep applies
  , mcDeconStrength :: !Double -- ^ Foreground color-spill unmixing weight in @[0.0, 1.0]@
  } deriving (Eq, Show)

-- | Balanced default configuration for solid-backdrop cutouts.
defaultMattingConfig :: MattingConfig
defaultMattingConfig = MattingConfig
  { mcTolerance     = 34.0
  , mcSoftness      = 22.0
  , mcDeconStrength = 0.75
  }

-- | Axis-aligned integer bounding box of a foreground subject in pixel coordinates.
data BoundingBox = BoundingBox
  { bbX       :: !Int  -- ^ Left-most pixel column (0-based)
  , bbY       :: !Int  -- ^ Top-most pixel row (0-based)
  , bbWidth   :: !Int  -- ^ Width in pixels
  , bbHeight  :: !Int  -- ^ Height in pixels
  , bbIsEmpty :: !Bool -- ^ 'True' when no pixel met the alpha threshold
  } deriving (Eq, Show)

-- | Calibrated NEMA DICOM PS3.3 Section 10.7.1.3 pixel-spacing pair.
--
-- Value 1 is vertical row spacing (distance between adjacent row centers in mm);
-- Value 2 is horizontal column spacing (distance between adjacent column centers in mm).
data SpacingPair = SpacingPair
  { spRowSpacing :: !Double -- ^ Vertical physical distance (mm) between adjacent row centers
  , spColSpacing :: !Double -- ^ Horizontal physical distance (mm) between adjacent column centers
  } deriving (Eq, Show)

-- | 2D single-channel 8-bit alpha mask stored in row-major order.
data AlphaMask = AlphaMask
  { amWidth  :: !Int
  , amHeight :: !Int
  , amData   :: !(UArray Int Word8)
  } deriving (Eq, Show)

-- | 2D 8-bit unassociated RGBA image stored in interleaved row-major order
-- (@[R0, G0, B0, A0, R1, ...]@).
data RGBAImage = RGBAImage
  { imgWidth  :: !Int
  , imgHeight :: !Int
  , imgData   :: !(UArray Int Word8)
  } deriving (Eq, Show)

-- | Smart constructor validating dimensions and buffer length for an 'AlphaMask'.
mkAlphaMask :: Int -> Int -> [Word8] -> Either String AlphaMask
mkAlphaMask w h bytes
  | w <= 0 || h <= 0 = Left "AlphaMask dimensions must be strictly positive"
  | expected /= actual =
      Left ("AlphaMask buffer length mismatch: expected " ++ show expected ++ ", got " ++ show actual)
  | otherwise = Right (AlphaMask w h (listArray (0, expected - 1) bytes))
  where
    expected = w * h
    actual   = length bytes

-- | Smart constructor validating dimensions and buffer length for an 'RGBAImage'.
mkRGBAImage :: Int -> Int -> [Word8] -> Either String RGBAImage
mkRGBAImage w h bytes
  | w <= 0 || h <= 0 = Left "RGBAImage dimensions must be strictly positive"
  | expected /= actual =
      Left ("RGBAImage buffer length mismatch: expected " ++ show expected ++ ", got " ++ show actual)
  | otherwise = Right (RGBAImage w h (listArray (0, expected - 1) bytes))
  where
    expected = w * h * 4
    actual   = length bytes

-- | Read an alpha sample at @(x, y)@, clamping out-of-range coordinates to the edge.
alphaAt :: AlphaMask -> Int -> Int -> Word8
alphaAt (AlphaMask w h arr) x y =
  let cx = clampInt 0 (w - 1) x
      cy = clampInt 0 (h - 1) y
   in arr ! (cy * w + cx)

-- | Read an 'RGBA8' pixel at @(x, y)@, clamping out-of-range coordinates to the edge.
pixelAt :: RGBAImage -> Int -> Int -> RGBA8
pixelAt (RGBAImage w h arr) x y =
  let cx = clampInt 0 (w - 1) x
      cy = clampInt 0 (h - 1) y
      p  = (cy * w + cx) * 4
   in RGBA8 (arr ! p) (arr ! (p + 1)) (arr ! (p + 2)) (arr ! (p + 3))

-- | Clamp a floating-point scalar to @[lo, hi]@.
clampDouble :: Double -> Double -> Double -> Double
clampDouble lo hi v = max lo (min hi v)

-- | Clamp an integer to @[lo, hi]@.
clampInt :: Int -> Int -> Int -> Int
clampInt lo hi v = max lo (min hi v)

-- | Clamp a floating-point scalar to @[0.0, 255.0]@ and round to 'Word8'.
-- Returns @0@ on @NaN@.
roundWord8 :: Double -> Word8
roundWord8 v
  | isNaN v   = 0
  | otherwise = round (clampDouble 0.0 255.0 v)
