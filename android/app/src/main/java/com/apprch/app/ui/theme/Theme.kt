package com.apprch.app.ui.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import com.apprch.app.data.rememberDarkTheme

private val ApprchLight = lightColorScheme(
    primary = ApprchColors.Primary500,
    onPrimary = ApprchColors.White,
    primaryContainer = ApprchColors.Primary100,
    onPrimaryContainer = ApprchColors.Primary900,
    secondary = ApprchColors.Secondary500,
    onSecondary = ApprchColors.White,
    secondaryContainer = ApprchColors.Secondary100,
    onSecondaryContainer = ApprchColors.Secondary900,
    tertiary = ApprchColors.Tertiary500,
    onTertiary = ApprchColors.Neutral900,
    tertiaryContainer = ApprchColors.Tertiary100,
    onTertiaryContainer = ApprchColors.Tertiary900,
    background = ApprchColors.Neutral100,
    onBackground = ApprchColors.Neutral900,
    surface = ApprchColors.Neutral100,
    onSurface = ApprchColors.Neutral900,
    surfaceVariant = ApprchColors.Neutral200,
    onSurfaceVariant = ApprchColors.Neutral600,
    outline = ApprchColors.Neutral400,
    outlineVariant = ApprchColors.Neutral300
)

private val ApprchDark = darkColorScheme(
    primary = ApprchColors.Primary300,
    onPrimary = ApprchColors.Primary900,
    primaryContainer = ApprchColors.Primary800,
    onPrimaryContainer = ApprchColors.Primary100,
    secondary = ApprchColors.Secondary300,
    onSecondary = ApprchColors.Secondary900,
    secondaryContainer = ApprchColors.Secondary800,
    onSecondaryContainer = ApprchColors.Secondary100,
    tertiary = ApprchColors.Tertiary300,
    onTertiary = ApprchColors.Tertiary900,
    tertiaryContainer = ApprchColors.Tertiary800,
    onTertiaryContainer = ApprchColors.Tertiary100,
    background = ApprchColors.Neutral900,
    onBackground = ApprchColors.Neutral100,
    surface = ApprchColors.Neutral900,
    onSurface = ApprchColors.Neutral100,
    surfaceVariant = ApprchColors.Neutral800,
    onSurfaceVariant = ApprchColors.Neutral400,
    outline = ApprchColors.Neutral600,
    outlineVariant = ApprchColors.Neutral700
)

@Composable
fun ApprchTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = if (rememberDarkTheme()) ApprchDark else ApprchLight,
        content = content
    )
}
