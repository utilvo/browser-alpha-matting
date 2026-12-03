package io.github.utilvo.alphamatting;

import org.gradle.api.Project;
import org.gradle.testfixtures.ProjectBuilder;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import javax.imageio.ImageIO;
import java.awt.image.BufferedImage;
import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

class AlphaMattingPluginTest {

    @Test
    void registersAuditAndSanitizeTasks() {
        Project project = ProjectBuilder.builder().build();
        project.getPlugins().apply("io.github.utilvo.alpha-matting");

        assertNotNull(project.getExtensions().findByName("alphaMatting"));
        assertNotNull(project.getTasks().findByName("auditAlphaMatting"));
        assertNotNull(project.getTasks().findByName("sanitizeZeroAlphaPngs"));
    }

    @Test
    void auditsAndSanitizesDirtyZeroAlphaPng(@TempDir Path tempDir) throws Exception {
        Project project = ProjectBuilder.builder().withProjectDir(tempDir.toFile()).build();
        project.getPlugins().apply("io.github.utilvo.alpha-matting");

        Path assets = tempDir.resolve("src/main/resources");
        Files.createDirectories(assets);

        BufferedImage dirty = new BufferedImage(2, 2, BufferedImage.TYPE_INT_ARGB);
        dirty.setRGB(0, 0, 0x00FFFFFF);
        dirty.setRGB(1, 0, 0xFF102030);
        dirty.setRGB(0, 1, 0x80405060);
        dirty.setRGB(1, 1, 0x00000000);
        ImageIO.write(dirty, "PNG", assets.resolve("sprite.png").toFile());

        AlphaMattingExtension ext = project.getExtensions().getByType(AlphaMattingExtension.class);
        ext.getAssetsDir().set(assets.toFile());

        AlphaMattingAuditTask auditTask = (AlphaMattingAuditTask) project.getTasks().getByName("auditAlphaMatting");
        auditTask.auditAssets();
        File report = ext.getReportFile().get().getAsFile();
        assertTrue(report.exists());
        String json = Files.readString(report.toPath());
        assertTrue(json.contains("\"zeroAlphaRgbLeakRatio\": 0.500000"));

        AlphaMattingSanitizeTask sanTask = (AlphaMattingSanitizeTask) project.getTasks().getByName("sanitizeZeroAlphaPngs");
        sanTask.sanitizeAssets();
        File cleanedFile = ext.getSanitizedOutputDir().get().file("sprite.png").getAsFile();
        assertTrue(cleanedFile.exists());
        BufferedImage cleaned = ImageIO.read(cleanedFile);
        assertEquals(0x00000000, cleaned.getRGB(0, 0));
    }

    @Test
    void unmixesSemiTransparentForegroundAccurately() {
        int unmixed = RgbaDecontaminationMath.unmixForegroundChannel(120, 20, 128, 0.05);
        assertTrue(Math.abs(unmixed - 220) <= 2);
        assertEquals(0, RgbaDecontaminationMath.unmixForegroundChannel(255, 255, 0, 0.05));
    }
}
