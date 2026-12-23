package com.z50iiconnect.app.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.graphics.Color

/** Resolved colors for one theme. Screens read the composable getters below, so switching
 *  [Z50Theme]'s darkTheme flag recomposes every screen with the new palette. */
data class ZPalette(
    val isDark: Boolean,
    val background: Color,
    val surface1: Color,
    val surface2: Color,
    val border: Color,
    val track: Color,
    val ink: Color,       // text/icons drawn on accent fills; background in dialogs uses dedicated dark values
    val textMain: Color,
    val textMuted: Color,
    val accent: Color,
    val okGreen: Color,
    val warnRed: Color,
    val infoBlue: Color,
)

val DarkPalette = ZPalette(
    isDark = true,
    background = Color(0xFF0C0E12),
    surface1 = Color(0xFF15181E),
    surface2 = Color(0xFF20242C),
    border = Color(0xFF262B34),
    track = Color(0xFF15171B),
    ink = Color(0xFF0E0F12),
    textMain = Color(0xFFF2F3F5),
    textMuted = Color(0xFF959EAC),
    accent = Color(0xFFFFB300),
    okGreen = Color(0xFF63D18B),
    warnRed = Color(0xFFFF6B6B),
    infoBlue = Color(0xFF7FD1FF),
)

/** Default theme: white background, white cards, dark text, readable dark amber accent. */
val LightPalette = ZPalette(
    isDark = false,
    background = Color(0xFFF6F7F9),
    surface1 = Color(0xFFFFFFFF),
    surface2 = Color(0xFFF0F2F6),
    border = Color(0xFFE4E8EF),
    track = Color(0xFFEAEDF2),
    ink = Color(0xFFFFFFFF),
    textMain = Color(0xFF15171C),
    textMuted = Color(0xFF687180),
    accent = Color(0xFFB26A00),
    okGreen = Color(0xFF1B7F46),
    warnRed = Color(0xFFC62828),
    infoBlue = Color(0xFF0B6FA8),
)

val LocalZPalette = staticCompositionLocalOf { LightPalette }

val Ink: Color
    @Composable @ReadOnlyComposable get() = LocalZPalette.current.ink
val Surface1: Color
    @Composable @ReadOnlyComposable get() = LocalZPalette.current.surface1
val Surface2: Color
    @Composable @ReadOnlyComposable get() = LocalZPalette.current.surface2
val TextMain: Color
    @Composable @ReadOnlyComposable get() = LocalZPalette.current.textMain
val TextMuted: Color
    @Composable @ReadOnlyComposable get() = LocalZPalette.current.textMuted
val Amber: Color
    @Composable @ReadOnlyComposable get() = LocalZPalette.current.accent
val OkGreen: Color
    @Composable @ReadOnlyComposable get() = LocalZPalette.current.okGreen
val WarnRed: Color
    @Composable @ReadOnlyComposable get() = LocalZPalette.current.warnRed
val InfoBlue: Color
    @Composable @ReadOnlyComposable get() = LocalZPalette.current.infoBlue
val BorderColor: Color
    @Composable @ReadOnlyComposable get() = LocalZPalette.current.border
val TrackColor: Color
    @Composable @ReadOnlyComposable get() = LocalZPalette.current.track
val AppBackground: Color
    @Composable @ReadOnlyComposable get() = LocalZPalette.current.background

/** Fixed light-on-photo overlay chip color; intentionally identical in both themes. */
val PhotoTagBackground = Color(0xCC0E0F12)

/** Primary CTA gradient: warm amber tech accent that works on both light and dark surfaces. */
val AccentGradientStart: Color
    @Composable @ReadOnlyComposable get() = if (LocalZPalette.current.isDark) Color(0xFFFFC857) else Color(0xFFFFD36A)
val AccentGradientEnd: Color
    @Composable @ReadOnlyComposable get() = Color(0xFFFF9F1A)
val OnAccentGradient: Color
    @Composable @ReadOnlyComposable get() = Color(0xFF201400)

private fun scheme(p: ZPalette) = if (p.isDark) {
    darkColorScheme(
        primary = p.accent,
        onPrimary = Color(0xFF1A1200),
        primaryContainer = Color(0xFF3E2E00),
        onPrimaryContainer = Color(0xFFFFDF9E),
        secondary = p.infoBlue,
        onSecondary = Color(0xFF04202E),
        tertiary = p.okGreen,
        background = p.background,
        onBackground = p.textMain,
        surface = p.surface1,
        onSurface = p.textMain,
        surfaceVariant = p.surface2,
        onSurfaceVariant = p.textMuted,
        outline = Color(0xFF3A3F4A),
        error = p.warnRed,
        onError = Color(0xFF2A0505),
    )
} else {
    lightColorScheme(
        primary = p.accent,
        onPrimary = Color.White,
        primaryContainer = Color(0xFFFFE2B8),
        onPrimaryContainer = Color(0xFF3A2300),
        secondary = p.infoBlue,
        onSecondary = Color.White,
        tertiary = p.okGreen,
        background = p.background,
        onBackground = p.textMain,
        surface = p.surface1,
        onSurface = p.textMain,
        surfaceVariant = p.surface2,
        onSurfaceVariant = p.textMuted,
        outline = p.border,
        error = p.warnRed,
        onError = Color.White,
    )
}

@Composable
fun Z50Theme(darkTheme: Boolean = false, content: @Composable () -> Unit) {
    val palette = if (darkTheme) DarkPalette else LightPalette
    CompositionLocalProvider(LocalZPalette provides palette) {
        MaterialTheme(colorScheme = scheme(palette), content = content)
    }
}