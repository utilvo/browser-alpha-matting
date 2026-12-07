-- |
-- Module      : Graphics.AlphaMatting.HybridFusion
-- Description : Dual-engine alpha fusion and BFS enclosed-counter detection
-- Copyright   : (c) 2026 Islam Ayoub
-- License     : MIT
-- Maintainer  : info@utilvo.com
-- Stability   : stable
-- Portability : Haskell2010
--
-- Dual-engine mask fusion combining neural saliency masks with deterministic
-- color-key masks, plus non-recursive BFS connected-component enclosed-counter
-- detection (for letter counters inside O, A, B, P or mug handles).
module Graphics.AlphaMatting.HybridFusion
  ( FusionMode (..)
  , fuseHybridAlpha
  , detectEnclosedCounters
  ) where

import Control.Monad (forM_, when)
import Control.Monad.ST (ST)
import Data.Array.MArray (newArray, readArray, writeArray)
import Data.Array.ST (STUArray, runSTUArray)
import Data.Array.Unboxed (UArray, (!), listArray)
import Data.STRef (STRef, newSTRef, readSTRef, writeSTRef)
import Data.Word (Word8)
import Graphics.AlphaMatting.Types (AlphaMask (..))

-- | Strategy for combining a neural saliency mask with a color-key alpha mask.
data FusionMode
  = NeuralWithCounters -- ^ Carve high-confidence neural interiors where color-key detects backdrop (@ca < 64@)
  | FusionMin          -- ^ Pointwise minimum of both masks
  | FusionMax          -- ^ Pointwise maximum of both masks
  deriving (Eq, Show)

-- | Fuse a neural saliency 'AlphaMask' with a deterministic color-key 'AlphaMask'.
-- Returns 'Left' if the two masks have different dimensions.
fuseHybridAlpha :: FusionMode -> Word8 -> AlphaMask -> AlphaMask -> Either String AlphaMask
fuseHybridAlpha mode interiorConfidence (AlphaMask nw nh nArr) (AlphaMask cw ch cArr)
  | nw /= cw || nh /= ch =
      Left "Neural and color-key AlphaMask dimensions must match"
  | otherwise =
      let total = nw * nh
          fusePx :: Int -> Word8
          fusePx i =
            let na = nArr ! i
                ca = cArr ! i
             in case mode of
                  FusionMin -> min na ca
                  FusionMax -> max na ca
                  NeuralWithCounters
                    | na == 0                             -> 0
                    | na >= interiorConfidence && ca < 64 -> ca
                    | otherwise                           -> na
          vals = [fusePx i | i <- [0 .. total - 1]]
       in Right (AlphaMask nw nh (listArray (0, total - 1) vals))

-- | Distinguish exterior border-connected background regions from enclosed interior
-- pockets (e.g. letter counters inside O, A, B, P) via a non-recursive BFS flood fill.
--
-- Pixels with @alpha < threshold@ that are NOT reachable from the image perimeter
-- are marked @255@ in the returned 'AlphaMask'; all other pixels are @0@.
detectEnclosedCounters :: Word8 -> AlphaMask -> AlphaMask
detectEnclosedCounters threshold (AlphaMask w h arr) =
  let total  = w * h
      outArr = runSTUArray $ do
        visited <- newArray (0, total - 1) 0 :: ST s (STUArray s Int Word8)
        queue   <- newArray (0, total - 1) 0 :: ST s (STUArray s Int Int)
        headRef <- newSTRef (0 :: Int)
        tailRef <- newSTRef (0 :: Int)

        let enqueueIfBg :: Int -> ST s ()
            enqueueIfBg idx = do
              vis <- readArray visited idx
              when (vis == 0 && (arr ! idx) < threshold) $ do
                writeArray visited idx 1
                t <- readSTRef tailRef
                writeArray queue t idx
                writeSTRef tailRef (t + 1)

        forM_ [0 .. w - 1] $ \x -> do
          enqueueIfBg x
          enqueueIfBg ((h - 1) * w + x)

        forM_ [0 .. h - 1] $ \y -> do
          enqueueIfBg (y * w)
          enqueueIfBg (y * w + (w - 1))

        bfsLoop visited queue headRef tailRef w h threshold arr

        enclosed <- newArray (0, total - 1) 0 :: ST s (STUArray s Int Word8)
        forM_ [0 .. total - 1] $ \i -> do
          vis <- readArray visited i
          when ((arr ! i) < threshold && vis == 0) $
            writeArray enclosed i 255
        return enclosed
   in AlphaMask w h outArr

bfsLoop
  :: STUArray s Int Word8
  -> STUArray s Int Int
  -> STRef s Int
  -> STRef s Int
  -> Int
  -> Int
  -> Word8
  -> UArray Int Word8
  -> ST s ()
bfsLoop visited queue headRef tailRef w h threshold arr = step
  where
    tryEnqueue :: Int -> ST s ()
    tryEnqueue idx = do
      vis <- readArray visited idx
      when (vis == 0 && (arr ! idx) < threshold) $ do
        writeArray visited idx 1
        t <- readSTRef tailRef
        writeArray queue t idx
        writeSTRef tailRef (t + 1)

    step :: ST s ()
    step = do
      hd <- readSTRef headRef
      tl <- readSTRef tailRef
      when (hd < tl) $ do
        cur <- readArray queue hd
        writeSTRef headRef (hd + 1)
        let (y, x) = cur `divMod` w
        when (x > 0)     $ tryEnqueue (cur - 1)
        when (x + 1 < w) $ tryEnqueue (cur + 1)
        when (y > 0)     $ tryEnqueue (cur - w)
        when (y + 1 < h) $ tryEnqueue (cur + w)
        step
