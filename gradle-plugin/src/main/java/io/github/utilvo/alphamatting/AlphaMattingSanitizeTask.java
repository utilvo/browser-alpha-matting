package io.github.utilvo.alphamatting;

import org.gradle.api.DefaultTask;
import org.gradle.api.file.DirectoryProperty;
import org.gradle.api.tasks.InputDirectory;
import org.gradle.api.tasks.Optional;
import org.gradle.api.tasks.OutputDirectory;
import org.gradle.api.tasks.PathSensitive;
import org.gradle.api.tasks.PathSensitivity;
import org.gradle.api.tasks.TaskAction;

import javax.imageio.ImageIO;
import java.awt.image.BufferedImage;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;
import java.util.stream.Collectors;
import java.util.stream.Stream;

/**
 * Gradle build task that zeroes out residual RGB color channels on fully transparent
 * ({@code alpha == 0}) pixels across PNG assets, preventing GPU bilinear texture-atlas
 * color bleeding and improving DEFLATE compression efficiency.
 */
public abstract class AlphaMattingSanitizeTask extends DefaultTask {

    /**
     * Default task constructor injected by Gradle.
     */
    public AlphaMattingSanitizeTask() {
    }

    /**
     * Input directory containing source PNG assets.
     *
     * @return input directory property
     */
    @InputDirectory
    @Optional
    @PathSensitive(PathSensitivity.RELATIVE)
    public abstract DirectoryProperty getAssetsDir();

    /**
     * Destination directory where zero-alpha-sanitized PNG assets are written.
     *
     * @return sanitized output directory property
     */
    @OutputDirectory
    public abstract DirectoryProperty getSanitizedOutputDir();

    /**
     * Zeroes out RGB channels on {@code alpha == 0} pixels across all input PNG files.
     *
     * @throws IOException if reading or writing PNG files fails
     */
    @TaskAction
    public void sanitizeAssets() throws IOException {
        File outRoot = getSanitizedOutputDir().get().getAsFile();
        if (!outRoot.exists()) {
            outRoot.mkdirs();
        }
        if (!getAssetsDir().isPresent() || !getAssetsDir().get().getAsFile().exists()) {
            getLogger().lifecycle("[alpha-matting] No assetsDir found; skipping PNG zero-alpha sanitization.");
            return;
        }

        Path inRoot = getAssetsDir().get().getAsFile().toPath();
        List<Path> pngPaths;
        try (Stream<Path> walk = Files.walk(inRoot)) {
            pngPaths = walk
                    .filter(Files::isRegularFile)
                    .filter(p -> p.getFileName().toString().toLowerCase(Locale.ROOT).endsWith(".png"))
                    .sorted(Comparator.comparing(Path::toString))
                    .collect(Collectors.toList());
        }

        long cleanedPixelsTotal = 0;
        for (Path srcPath : pngPaths) {
            BufferedImage src = ImageIO.read(srcPath.toFile());
            if (src == null) {
                continue;
            }
            int w = src.getWidth();
            int h = src.getHeight();
            BufferedImage dst = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB);

            for (int y = 0; y < h; y++) {
                for (int x = 0; x < w; x++) {
                    int argb = src.getRGB(x, y);
                    int a = (argb >>> 24) & 0xFF;
                    if (a == 0) {
                        if ((argb & 0x00FFFFFF) != 0) {
                            cleanedPixelsTotal++;
                        }
                        dst.setRGB(x, y, 0x00000000);
                    } else {
                        dst.setRGB(x, y, argb);
                    }
                }
            }

            Path rel = inRoot.relativize(srcPath);
            Path targetPath = outRoot.toPath().resolve(rel);
            if (targetPath.getParent() != null) {
                Files.createDirectories(targetPath.getParent());
            }
            ImageIO.write(dst, "PNG", targetPath.toFile());
        }

        getLogger().lifecycle(
                "[alpha-matting] Sanitized {} PNG asset(s) ({} dirty zero-alpha pixels cleared) -> {}",
                pngPaths.size(),
                cleanedPixelsTotal,
                outRoot.getAbsolutePath()
        );
    }
}
