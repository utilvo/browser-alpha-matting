# Gradle RGBA Alpha Matting & Zero-Alpha PNG Sanitizer Plugin (`io.github.utilvo.alpha-matting`)

Deterministic **Gradle 7.6+ / 8.x** build verification and asset-sanitization plugin for **Java**, **Kotlin**, **Android**, **Compose Multiplatform**, and **LibGDX / LWJGL** projects using 32-bit unassociated RGBA PNG sprites, icons, and UI cutouts.

- **Plugin ID:** `io.github.utilvo.alpha-matting`
- **Latest Version:** `1.1.3`
- **Minimum Java Runtime:** Java 11+
- **Configuration Cache:** Officially supported (`configurationCache = true` — uses lazy `DirectoryProperty`, `RegularFileProperty`, and `Property<T>` APIs with zero `Project` references during task execution)
- **Interactive Reference Studio:** [https://utilvo.com/background-remover](https://utilvo.com/background-remover)
- **Source Repository:** [https://github.com/utilvo/browser-alpha-matting/tree/main/gradle-plugin](https://github.com/utilvo/browser-alpha-matting/tree/main/gradle-plugin)

---

## Why Use This Plugin in CI/CD & Asset Pipelines?

When graphic editors or background-removal pipelines export 32-bit unassociated RGBA PNGs (`ISO/IEC 15948`), pixels with `alpha == 0` frequently retain hidden non-zero RGB color bytes (for example, `0x00FFFFFF` pure white behind an erased backdrop):

1. **GPU Bilinear Texture Bleeding (Dark/White Fringes):** OpenGL, Vulkan, Metal, and Android hardware samplers interpolate neighboring texel RGB channels *before* multiplying alpha unless premultiplied, causing bright white or dark fringes around UI icons and 2D game sprites.
2. **Inflated PNG Bundle Size:** Non-zero RGB noise in transparent regions reduces scanline filter compressibility (`Paeth` / `Up`), inflating APK/JAR asset sizes by 8%–25%.
3. **Unintended Hidden Pixel Leaks:** Erased foreground layers cleared only in the alpha channel can still be recovered by setting `alpha = 255` if RGB channels were not zeroed.

---

## Quick Start

### Kotlin DSL (`build.gradle.kts`)

```kotlin
plugins {
    id("io.github.utilvo.alpha-matting") version "1.1.3"
}

alphaMatting {
    // Directory containing PNG icons, cutouts, or texture-atlas sprites
    assetsDir.set(layout.projectDirectory.dir("src/main/resources/icons"))

    // JSON report written by ./gradlew auditAlphaMatting
    reportFile.set(layout.buildDirectory.file("reports/alpha-matting/audit-report.json"))

    // Output directory written by ./gradlew sanitizeZeroAlphaPngs
    sanitizedOutputDir.set(layout.buildDirectory.dir("generated/sanitized-rgba-assets"))

    // Fail CI verification if > 2% of transparent pixels retain non-zero RGB bytes
    maxZeroAlphaLeakRatio.set(0.02)
    failOnDirtyZeroAlpha.set(true)
}
```

### Groovy DSL (`build.gradle`)

```groovy
plugins {
    id 'io.github.utilvo.alpha-matting' version '1.1.3'
}

alphaMatting {
    assetsDir = layout.projectDirectory.dir('src/main/resources')
    reportFile = layout.buildDirectory.file('reports/alpha-matting/audit-report.json')
    sanitizedOutputDir = layout.buildDirectory.dir('generated/sanitized-rgba-assets')
    maxZeroAlphaLeakRatio = 0.05d
    failOnDirtyZeroAlpha = true
}
```

---

## Extension Reference (`alphaMatting { ... }`)

| Property | Gradle Type | Default Value | Description |
| :--- | :--- | :--- | :--- |
| `assetsDir` | `DirectoryProperty` | `src/main/resources` (if present) | Root directory scanned recursively for `.png` files. |
| `reportFile` | `RegularFileProperty` | `build/reports/alpha-matting/audit-report.json` | Destination JSON report emitted by `auditAlphaMatting`. |
| `sanitizedOutputDir` | `DirectoryProperty` | `build/generated/sanitized-rgba-assets` | Destination directory where cleaned `.png` files are written by `sanitizeZeroAlphaPngs`. |
| `maxZeroAlphaLeakRatio` | `Property<Double>` | `0.05` (`5.0%`) | Threshold ratio (`dirtyZeroAlphaPixels / transparentPixels`) above which a PNG is flagged dirty. |
| `failOnDirtyZeroAlpha` | `Property<Boolean>` | `false` | Throws `GradleException` during `auditAlphaMatting` if one or more PNGs exceed `maxZeroAlphaLeakRatio`. |

---

## Registered Gradle Tasks

- **`./gradlew auditAlphaMatting`** (`verification` group): Scans all `.png` files under `assetsDir`, computes opaque, semi-transparent trimap (`0 < alpha < 255`), and dirty zero-alpha pixel ratios, writes a deterministic JSON report, and optionally fails CI builds when leakage exceeds `maxZeroAlphaLeakRatio`.
- **`./gradlew sanitizeZeroAlphaPngs`** (`build` group): Losslessly clears residual RGB bytes on `alpha == 0` pixels (`0x00RRGGBB -> 0x00000000`) while keeping `1 <= alpha <= 255` pixels untouched.

## Building & Testing Locally

```bash
cd gradle-plugin
gradle test javadoc
```

## License

MIT License — Copyright (c) 2026 Islam Ayoub / Utilvo (`info@utilvo.com`).
