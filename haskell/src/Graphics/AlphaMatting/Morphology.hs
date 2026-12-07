-- |
-- Module      : Graphics.AlphaMatting.Morphology
-- Description : Separable morphological boundary shift, tent feathering, and subject bounding box
-- Copyright   : (c) 2026 Islam Ayoub
-- License     : MIT
-- Maintainer  : info@utilvo.com
-- Stability   : stable
-- Portability : Haskell2010
--
-- Separable O(W*H) morphological boundary dilation/erosion, two-pass
-- sliding-accumulator tent feathering, and tight foreground bounding boxes.
module Graphics.AlphaMatting.Morphology
  ( shiftAlphaBoundary
  , featherAlphaSeparable
  , computeAlphaBoundingBox
  ) where

import Control.Monad (forM_)
import Control.Monad.ST (ST)
import Data.Array.MArray (newArray, readArray, writeArray)
import Data.Array.ST (STUArray, runSTUArray)
import Data.Array.Unboxed ((!))
import Data.Word (Word8)
import Graphics.AlphaMatting.Types
  ( AlphaMask (..)
  , BoundingBox (..)
  , clampInt
  , roundWord8
  )

-- | Expand (@shiftPx > 0@, dilation) or contract (@shiftPx < 0@, erosion) an
-- 'AlphaMask' boundary using separable horizontal and vertical max/min passes.
-- Radius is clamped to @[0, 16]@.
shiftAlphaBoundary :: Int -> AlphaMask -> AlphaMask
shiftAlphaBoundary shiftPx mask@(AlphaMask w h srcArr)
  | shiftPx == 0 = mask
  | otherwise    =
      let dilate = shiftPx > 0
          rad    = min 16 (abs shiftPx)
          total  = w * h
          outArr = runSTUArray $ do
            horiz <- newArray (0, total - 1) 0 :: ST s (STUArray s Int Word8)
            out   <- newArray (0, total - 1) 0 :: ST s (STUArray s Int Word8)

            forM_ [0 .. h - 1] $ \y -> do
              let rowOff = y * w
              forM_ [0 .. w - 1] $ \x -> do
                let xStart = max 0 (x - rad)
                    xEnd   = min (w - 1) (x + rad)
                    best   = foldl (pickExtreme dilate) (if dilate then 0 else 255)
                               [srcArr ! (rowOff + kx) | kx <- [xStart .. xEnd]]
                writeArray horiz (rowOff + x) best

            forM_ [0 .. w - 1] $ \x ->
              forM_ [0 .. h - 1] $ \y -> do
                let yStart = max 0 (y - rad)
                    yEnd   = min (h - 1) (y + rad)
                best <- foldExtremeST dilate horiz w x yStart yEnd
                writeArray out (y * w + x) best

            return out
       in AlphaMask w h outArr

pickExtreme :: Bool -> Word8 -> Word8 -> Word8
pickExtreme True  a b = max a b
pickExtreme False a b = min a b

foldExtremeST :: Bool -> STUArray s Int Word8 -> Int -> Int -> Int -> Int -> ST s Word8
foldExtremeST dilate arr w x yStart yEnd = go yStart (if dilate then 0 else 255)
  where
    go :: Int -> Word8 -> ST s Word8
    go ky acc
      | ky > yEnd = return acc
      | otherwise = do
          v <- readArray arr (ky * w + x)
          go (ky + 1) (pickExtreme dilate acc v)

-- | Two-pass separable box-blur (triangular tent kernel) feathering over an 'AlphaMask'
-- in O(W*H) time via a sliding integer accumulator.
featherAlphaSeparable :: Int -> AlphaMask -> AlphaMask
featherAlphaSeparable rawRadius mask@(AlphaMask w h srcArr)
  | rawRadius <= 0 = mask
  | otherwise      =
      let rad        = rawRadius
          total      = w * h
          kernelSize = fromIntegral (2 * rad + 1) :: Double
          outArr     = runSTUArray $ do
            cur <- newArray (0, total - 1) 0 :: ST s (STUArray s Int Word8)
            tmp <- newArray (0, total - 1) 0 :: ST s (STUArray s Int Word8)
            dst <- newArray (0, total - 1) 0 :: ST s (STUArray s Int Word8)

            forM_ [0 .. total - 1] $ \i -> writeArray cur i (srcArr ! i)

            forM_ [(1 :: Int), 2] $ \_ -> do
              -- Horizontal sliding accumulator pass
              forM_ [0 .. h - 1] $ \y -> do
                let row = y * w
                edge0 <- readArray cur row
                initSum <- accumHorizInit cur row w rad (fromIntegral edge0 * (rad + 1))
                slideHoriz cur tmp row w rad kernelSize 0 initSum

              -- Vertical sliding accumulator pass
              forM_ [0 .. w - 1] $ \x -> do
                edge0 <- readArray tmp x
                initSum <- accumVertInit tmp x w h rad (fromIntegral edge0 * (rad + 1))
                slideVert tmp dst x w h rad kernelSize 0 initSum

              forM_ [0 .. total - 1] $ \i -> do
                v <- readArray dst i
                writeArray cur i v

            return dst
       in AlphaMask w h outArr

accumHorizInit :: STUArray s Int Word8 -> Int -> Int -> Int -> Int -> ST s Int
accumHorizInit buf row w rad acc0 = go 1 acc0
  where
    go :: Int -> Int -> ST s Int
    go ix acc
      | ix > rad  = return acc
      | otherwise = do
          v <- readArray buf (row + min (w - 1) ix)
          go (ix + 1) (acc + fromIntegral v)

slideHoriz
  :: STUArray s Int Word8
  -> STUArray s Int Word8
  -> Int -> Int -> Int -> Double -> Int -> Int -> ST s ()
slideHoriz srcBuf dstBuf row w rad kernelSize x acc
  | x >= w    = return ()
  | otherwise = do
      writeArray dstBuf (row + x) (roundWord8 (fromIntegral acc / kernelSize))
      let removeIdx = max 0 (x - rad)
          addIdx    = min (w - 1) (x + rad + 1)
      remV <- readArray srcBuf (row + removeIdx)
      addV <- readArray srcBuf (row + addIdx)
      slideHoriz srcBuf dstBuf row w rad kernelSize (x + 1) (acc + fromIntegral addV - fromIntegral remV)

accumVertInit :: STUArray s Int Word8 -> Int -> Int -> Int -> Int -> Int -> ST s Int
accumVertInit buf x w h rad acc0 = go 1 acc0
  where
    go :: Int -> Int -> ST s Int
    go iy acc
      | iy > rad  = return acc
      | otherwise = do
          v <- readArray buf (min (h - 1) iy * w + x)
          go (iy + 1) (acc + fromIntegral v)

slideVert
  :: STUArray s Int Word8
  -> STUArray s Int Word8
  -> Int -> Int -> Int -> Int -> Double -> Int -> Int -> ST s ()
slideVert srcBuf dstBuf x w h rad kernelSize y acc
  | y >= h    = return ()
  | otherwise = do
      writeArray dstBuf (y * w + x) (roundWord8 (fromIntegral acc / kernelSize))
      let removeY = max 0 (y - rad)
          addY    = min (h - 1) (y + rad + 1)
      remV <- readArray srcBuf (removeY * w + x)
      addV <- readArray srcBuf (addY * w + x)
      slideVert srcBuf dstBuf x w h rad kernelSize (y + 1) (acc + fromIntegral addV - fromIntegral remV)

-- | Compute the tight axis-aligned 'BoundingBox' enclosing all pixels with
-- @alpha >= threshold@, expanded symmetrically by @paddingRatio@ and clamped to image bounds.
computeAlphaBoundingBox :: Word8 -> Double -> AlphaMask -> BoundingBox
computeAlphaBoundingBox threshold paddingRatio (AlphaMask w h arr) =
  let step :: (Int, Int, Int, Int) -> (Int, Int) -> (Int, Int, Int, Int)
      step acc@(loX, loY, hiX, hiY) (px, py)
        | arr ! (py * w + px) >= threshold = (min loX px, min loY py, max hiX px, max hiY py)
        | otherwise                        = acc
      coords = [(cx, cy) | cy <- [0 .. h - 1], cx <- [0 .. w - 1]]
      (minX, minY, maxX, maxY) = foldl step (w, h, -1, -1) coords
   in if maxX < minX || maxY < minY
        then BoundingBox 0 0 w h True
        else
          let rawW = maxX - minX + 1
              rawH = maxY - minY + 1
              pad  = max 0.0 paddingRatio
              padX = round (fromIntegral rawW * pad) :: Int
              padY = round (fromIntegral rawH * pad) :: Int
              x0   = clampInt 0 (w - 1) (minX - padX)
              y0   = clampInt 0 (h - 1) (minY - padY)
              x1   = clampInt 0 (w - 1) (maxX + padX)
              y1   = clampInt 0 (h - 1) (maxY + padY)
           in BoundingBox x0 y0 (x1 - x0 + 1) (y1 - y0 + 1) False
