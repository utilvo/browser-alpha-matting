-- |
-- Module      : Graphics.AlphaMatting.Decontamination
-- Description : Foreground halo decontamination, Porter-Duff compositing, and alpha premultiplication
-- Copyright   : (c) 2026 Islam Ayoub
-- License     : MIT
-- Maintainer  : info@utilvo.com
-- Stability   : stable
-- Portability : Haskell2010
--
-- Analytical single-pixel halo unmixing, iterative 8-connected multi-pass
-- foreground color decontamination, unassociated Porter-Duff @over@ compositing,
-- and straight/premultiplied alpha conversion.
module Graphics.AlphaMatting.Decontamination
  ( decontaminatePixel
  , decontaminateForegroundColors
  , compositeOver
  , premultiplyRGBA
  , unpremultiplyRGBA
  ) where

import Control.Monad (forM_, when)
import Control.Monad.ST (ST)
import Data.Array.MArray (newArray, readArray, writeArray)
import Data.Array.ST (STUArray, runSTUArray)
import Data.Array.Unboxed ((!), listArray)
import Data.Word (Word8)
import Graphics.AlphaMatting.Types
  ( AlphaMask (..)
  , RGB8 (..)
  , RGBA8 (..)
  , RGBAImage (..)
  , clampDouble
  , clampInt
  , roundWord8
  )

-- | Analytically unmix a single boundary pixel observed as @C = alpha * F + (1 - alpha) * B@
-- with a stabilized denominator (@max 0.18 alpha@) blended by @strength@ in @[0.0, 1.0]@.
decontaminatePixel :: Double -> Double -> RGB8 -> RGB8 -> RGB8
decontaminatePixel rawAlpha rawStrength (RGB8 br bg bb) (RGB8 r g b) =
  let alpha    = clampDouble 0.0 1.0 rawAlpha
      strength = clampDouble 0.0 1.0 rawStrength
      safeA    = max 0.18 alpha
      unmix :: Word8 -> Word8 -> Word8
      unmix ch bgCh =
        let cf  = fromIntegral ch :: Double
            bcf = fromIntegral bgCh :: Double
            u   = (cf - (1.0 - alpha) * bcf) / safeA
         in roundWord8 (cf + (u - cf) * strength)
   in if alpha > 0.03 && alpha < 0.98 && strength > 0.0
        then RGB8 (unmix r br) (unmix g bg) (unmix b bb)
        else RGB8 r g b

-- | Iterative 8-connected foreground color decontamination across semi-transparent edges.
--
-- Starting from solid foreground pixels (@alpha >= 245@), each pass propagates pure
-- foreground RGB values outward into adjacent boundary pixels weighted by @(1 - alpha / 255)@,
-- removing background fringe spill without eroding the silhouette.
decontaminateForegroundColors :: Int -> RGBAImage -> AlphaMask -> RGBAImage
decontaminateForegroundColors passes (RGBAImage w h srcArr) (AlphaMask _ _ alphaArr) =
  let total      = w * h
      iterations = clampInt 1 8 passes
      outArr     = runSTUArray $ do
        outBuf   <- newArray (0, total * 4 - 1) 0 :: ST s (STUArray s Int Word8)
        solidBuf <- newArray (0, total - 1) 0 :: ST s (STUArray s Int Word8)
        nextBuf  <- newArray (0, total - 1) 0 :: ST s (STUArray s Int Word8)

        forM_ [0 .. total - 1] $ \i -> do
          let p = i * 4
              a = alphaArr ! i
          writeArray outBuf p       (srcArr ! p)
          writeArray outBuf (p + 1) (srcArr ! (p + 1))
          writeArray outBuf (p + 2) (srcArr ! (p + 2))
          writeArray outBuf (p + 3) a
          when (a >= 245) $ writeArray solidBuf i 1

        forM_ [1 .. iterations] $ \_ -> do
          forM_ [0 .. total - 1] $ \i -> do
            s <- readArray solidBuf i
            writeArray nextBuf i s

          forM_ [0 .. h - 1] $ \y ->
            forM_ [0 .. w - 1] $ \x -> do
              let idx = y * w + x
                  a   = alphaArr ! idx
              isSolid <- readArray solidBuf idx
              when (a > 0 && isSolid == 0) $ do
                (rSum, gSum, bSum, cnt) <- accumulateNeighbors outBuf solidBuf w h x y
                when (cnt > 0) $ do
                  let p        = idx * 4
                      fgWeight = 1.0 - (fromIntegral a / 255.0)
                      cntD     = fromIntegral cnt :: Double
                      pureR    = fromIntegral rSum / cntD
                      pureG    = fromIntegral gSum / cntD
                      pureB    = fromIntegral bSum / cntD
                  curR <- readArray outBuf p
                  curG <- readArray outBuf (p + 1)
                  curB <- readArray outBuf (p + 2)
                  writeArray outBuf p       (roundWord8 (fromIntegral curR * (1.0 - fgWeight) + pureR * fgWeight))
                  writeArray outBuf (p + 1) (roundWord8 (fromIntegral curG * (1.0 - fgWeight) + pureG * fgWeight))
                  writeArray outBuf (p + 2) (roundWord8 (fromIntegral curB * (1.0 - fgWeight) + pureB * fgWeight))
                  writeArray nextBuf idx 1

          forM_ [0 .. total - 1] $ \i -> do
            ns <- readArray nextBuf i
            writeArray solidBuf i ns

        return outBuf
   in RGBAImage w h outArr

-- | Sum RGB values of 8-connected neighbors currently marked solid.
accumulateNeighbors
  :: STUArray s Int Word8
  -> STUArray s Int Word8
  -> Int
  -> Int
  -> Int
  -> Int
  -> ST s (Int, Int, Int, Int)
accumulateNeighbors outBuf solidBuf w h x y =
  accumNeighborList outBuf solidBuf w neighbors (0, 0, 0, 0)
  where
    neighbors :: [(Int, Int)]
    neighbors =
      [ (nx, ny)
      | dy <- [-1 .. 1]
      , let ny = y + dy
      , ny >= 0 && ny < h
      , dx <- [-1 .. 1]
      , not (dx == 0 && dy == 0)
      , let nx = x + dx
      , nx >= 0 && nx < w
      ]

accumNeighborList
  :: STUArray s Int Word8
  -> STUArray s Int Word8
  -> Int
  -> [(Int, Int)]
  -> (Int, Int, Int, Int)
  -> ST s (Int, Int, Int, Int)
accumNeighborList _ _ _ [] acc = return acc
accumNeighborList outBuf solidBuf w ((nx, ny) : rest) acc@(rs, gs, bs, c) = do
  let nIdx = ny * w + nx
  s <- readArray solidBuf nIdx
  if s == 1
    then do
      let p = nIdx * 4
      nr <- readArray outBuf p
      ng <- readArray outBuf (p + 1)
      nb <- readArray outBuf (p + 2)
      accumNeighborList outBuf solidBuf w rest (rs + fromIntegral nr, gs + fromIntegral ng, bs + fromIntegral nb, c + 1)
    else accumNeighborList outBuf solidBuf w rest acc

-- | Composite an 'RGBAImage' with an 'AlphaMask' either onto a transparent canvas
-- ('Nothing', zeroing RGB where @alpha == 0@) or over a solid backdrop ('Just' 'RGB8').
compositeOver :: Maybe RGB8 -> RGBAImage -> AlphaMask -> RGBAImage
compositeOver mBackdrop (RGBAImage w h srcArr) (AlphaMask _ _ alphaArr) =
  let total = w * h
      bytes = case mBackdrop of
        Nothing ->
          concatMap
            (\i ->
              let p = i * 4
                  a = alphaArr ! i
               in if a == 0
                    then [0, 0, 0, 0]
                    else [srcArr ! p, srcArr ! (p + 1), srcArr ! (p + 2), a]
            )
            [0 .. total - 1]
        Just (RGB8 br bg bb) ->
          let brD = fromIntegral br :: Double
              bgD = fromIntegral bg :: Double
              bbD = fromIntegral bb :: Double
           in concatMap
                (\i ->
                  let p   = i * 4
                      t   = fromIntegral (alphaArr ! i) / 255.0
                      inv = 1.0 - t
                      r   = roundWord8 (fromIntegral (srcArr ! p)       * t + brD * inv)
                      g   = roundWord8 (fromIntegral (srcArr ! (p + 1)) * t + bgD * inv)
                      b   = roundWord8 (fromIntegral (srcArr ! (p + 2)) * t + bbD * inv)
                   in [r, g, b, 255]
                )
                [0 .. total - 1]
   in RGBAImage w h (listArray (0, total * 4 - 1) bytes)

-- | Convert straight (unassociated) 'RGBA8' to premultiplied 'RGBA8'.
premultiplyRGBA :: RGBA8 -> RGBA8
premultiplyRGBA (RGBA8 r g b a) =
  let t = fromIntegral a / 255.0
   in RGBA8
        (roundWord8 (fromIntegral r * t))
        (roundWord8 (fromIntegral g * t))
        (roundWord8 (fromIntegral b * t))
        a

-- | Convert premultiplied 'RGBA8' back to straight (unassociated) 'RGBA8'.
-- Returns transparent black when @alpha == 0@.
unpremultiplyRGBA :: RGBA8 -> RGBA8
unpremultiplyRGBA (RGBA8 _ _ _ 0) = RGBA8 0 0 0 0
unpremultiplyRGBA (RGBA8 r g b a) =
  let inv = 255.0 / fromIntegral a :: Double
   in RGBA8
        (roundWord8 (fromIntegral r * inv))
        (roundWord8 (fromIntegral g * inv))
        (roundWord8 (fromIntegral b * inv))
        a
