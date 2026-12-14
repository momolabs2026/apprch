package com.apprch.app.plus

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddCircle
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Dns
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.apprch.app.BuildConfig
import com.apprch.app.R
import kotlinx.coroutines.launch

fun PlusFeature.reasonRes(): Int = when (this) {
    PlusFeature.MoreMembers -> R.string.plus_reason_more_members
    PlusFeature.MoreGroups -> R.string.plus_reason_more_groups
    PlusFeature.MoreViews -> R.string.plus_reason_more_views
    PlusFeature.FullHistory -> R.string.plus_reason_full_history
    PlusFeature.CsvExport -> R.string.plus_reason_csv_export
    PlusFeature.MoreWidgets -> R.string.plus_reason_more_widgets
    PlusFeature.PersonSplit -> R.string.plus_reason_person_split
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

/** Why Plus exists, what it adds, and the plans. Copy lives in res/values/plus_strings.xml. */
@Composable
fun PaywallDialog(reason: PlusFeature? = null, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val isPlus by PlusStore.isPlus.collectAsState()
    val packages by PlusStore.packages.collectAsState()
    var selected by remember { mutableStateOf<com.revenuecat.purchases.Package?>(null) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(Unit) { PlusStore.refresh() }
    LaunchedEffect(isPlus) { if (isPlus && reason != null) onDismiss() }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(modifier = Modifier.fillMaxWidth().padding(16.dp), shape = MaterialTheme.shapes.extraLarge) {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()).padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                Text("Apprch Plus", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
                Text(stringResource(R.string.plus_title), style = MaterialTheme.typography.headlineSmall)
                reason?.let {
                    Surface(color = MaterialTheme.colorScheme.primaryContainer, shape = MaterialTheme.shapes.medium) {
                        Text(stringResource(it.reasonRes()), modifier = Modifier.padding(12.dp), fontWeight = FontWeight.SemiBold)
                    }
                }
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Point(Icons.Filled.CheckCircle, R.string.plus_point_free)
                    Point(Icons.Filled.Dns, R.string.plus_point_servers)
                    Point(Icons.Filled.AutoAwesome, R.string.plus_point_figurines)
                    Point(Icons.Filled.Favorite, R.string.plus_point_thanks)
                }
                Text(stringResource(R.string.plus_features_title), style = MaterialTheme.typography.titleMedium)
                // Only what's actually behind Plus (PlusRules.plusFeatures).
                PlusFeature.entries.filter(PlusRules::needsPlus).mapNotNull {
                    when (it) {
                        PlusFeature.MoreMembers -> R.string.plus_feature_members
                        PlusFeature.MoreGroups -> R.string.plus_feature_groups
                        PlusFeature.MoreViews -> R.string.plus_feature_views
                        PlusFeature.FullHistory -> R.string.plus_feature_history
                        PlusFeature.MoreWidgets -> R.string.plus_feature_widgets
                        PlusFeature.PersonSplit -> R.string.plus_feature_split
                        PlusFeature.CsvExport -> null
                    }
                }.forEach { Point(Icons.Filled.AddCircle, it) }

                when {
                    isPlus -> Text(stringResource(R.string.plus_thanks), color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.SemiBold)
                    !PlusStore.isAvailable -> Text(stringResource(R.string.plus_not_set_up), style = MaterialTheme.typography.bodySmall)
                    packages.isEmpty() -> CircularProgressIndicator(modifier = Modifier.align(Alignment.CenterHorizontally))
                    else -> {
                        val chosen = selected ?: packages.first()
                        packages.forEach { pkg ->
                            val isSelected = pkg.identifier == chosen.identifier
                            OutlinedCard(
                                onClick = { selected = pkg },
                                border = BorderStroke(if (isSelected) 2.dp else 1.dp,
                                    if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant),
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Column(Modifier.weight(1f)) {
                                        Text(pkg.periodLabel, fontWeight = FontWeight.SemiBold)
                                        pkg.trialLabel?.let { Text(it, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary) }
                                    }
                                    Text(pkg.priceLabel, fontWeight = FontWeight.SemiBold)
                                }
                            }
                        }
                        Button(
                            onClick = {
                                val activity = context.findActivity() ?: return@Button
                                scope.launch {
                                    busy = true
                                    message = PlusStore.purchase(activity, chosen)
                                    busy = false
                                }
                            },
                            enabled = !busy,
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text(if (chosen.trialLabel != null) "Start free trial" else "Get Apprch Plus")
                        }
                    }
                }

                Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
                    TextButton(onClick = { scope.launch { busy = true; message = PlusStore.restore(); busy = false } }) {
                        Text(stringResource(R.string.plus_restore))
                    }
                    Text(stringResource(R.string.plus_cancel_anytime), style = MaterialTheme.typography.bodySmall)
                    Row {
                        TextButton(onClick = { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(BuildConfig.TERMS_URL))) }) {
                            Text(stringResource(R.string.plus_terms))
                        }
                        TextButton(onClick = { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(BuildConfig.PRIVACY_URL))) }) {
                            Text(stringResource(R.string.plus_privacy))
                        }
                    }
                    TextButton(onClick = onDismiss) { Text("Close") }
                }
            }
        }
    }

    message?.let {
        AlertDialog(
            onDismissRequest = { message = null },
            confirmButton = { TextButton(onClick = { message = null }) { Text("OK") } },
            title = { Text("Apprch Plus") },
            text = { Text(it) }
        )
    }
}

@Composable
private fun Point(icon: ImageVector, textRes: Int) {
    Row(verticalAlignment = Alignment.Top) {
        Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
        Spacer(Modifier.width(12.dp))
        Text(stringResource(textRes), style = MaterialTheme.typography.bodyMedium)
    }
}
