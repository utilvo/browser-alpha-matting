package io.github.utilvo.alphamatting;

import org.gradle.api.Plugin;
import org.gradle.api.Project;
import org.gradle.api.file.Directory;

/**
 * Registers the {@code alphaMatting} DSL extension along with the
 * {@code auditAlphaMatting} and {@code sanitizeZeroAlphaPngs} tasks.
 */
public class AlphaMattingPlugin implements Plugin<Project> {

    /**
     * Default plugin constructor instantiated by Gradle.
     */
    public AlphaMattingPlugin() {
    }

    @Override
    public void apply(Project project) {
        AlphaMattingExtension extension = project.getExtensions()
                .create("alphaMatting", AlphaMattingExtension.class);

        Directory defaultAssets = project.getLayout().getProjectDirectory().dir("src/main/resources");
        if (defaultAssets.getAsFile().exists()) {
            extension.getAssetsDir().convention(defaultAssets);
        }
        extension.getReportFile().convention(
                project.getLayout().getBuildDirectory().file("reports/alpha-matting/audit-report.json")
        );
        extension.getSanitizedOutputDir().convention(
                project.getLayout().getBuildDirectory().dir("generated/sanitized-rgba-assets")
        );
        extension.getMaxZeroAlphaLeakRatio().convention(0.05);
        extension.getFailOnDirtyZeroAlpha().convention(false);

        project.getTasks().register("auditAlphaMatting", AlphaMattingAuditTask.class, task -> {
            task.setGroup("verification");
            task.setDescription("Audits 32-bit RGBA PNG assets for trimap boundary ratios and zero-alpha RGB byte leakage.");
            task.getAssetsDir().set(extension.getAssetsDir());
            task.getReportFile().set(extension.getReportFile());
            task.getMaxZeroAlphaLeakRatio().set(extension.getMaxZeroAlphaLeakRatio());
            task.getFailOnDirtyZeroAlpha().set(extension.getFailOnDirtyZeroAlpha());
        });

        project.getTasks().register("sanitizeZeroAlphaPngs", AlphaMattingSanitizeTask.class, task -> {
            task.setGroup("build");
            task.setDescription("Clears residual RGB bytes on alpha==0 pixels in PNG assets to prevent GPU texture bleeding.");
            task.getAssetsDir().set(extension.getAssetsDir());
            task.getSanitizedOutputDir().set(extension.getSanitizedOutputDir());
        });
    }
}
