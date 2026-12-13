package com.apprch.app.plus

import android.app.Activity
import android.content.Context
import com.apprch.app.BuildConfig
import com.revenuecat.purchases.CustomerInfo
import com.revenuecat.purchases.LogLevel
import com.revenuecat.purchases.Package
import com.revenuecat.purchases.PackageType
import com.revenuecat.purchases.PurchaseParams
import com.revenuecat.purchases.Purchases
import com.revenuecat.purchases.PurchasesConfiguration
import com.revenuecat.purchases.awaitCustomerInfo
import com.revenuecat.purchases.awaitLogIn
import com.revenuecat.purchases.awaitOfferings
import com.revenuecat.purchases.awaitPurchase
import com.revenuecat.purchases.awaitRestore
import com.revenuecat.purchases.models.Period
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/**
 * Apprch Plus through RevenueCat. Entitlement "plus"; products apprch_plus_monthly,
 * apprch_plus_yearly and (optional) apprch_plus_lifetime. The key comes from local.properties;
 * without it everyone is free.
 */
object PlusStore {
    const val ENTITLEMENT_ID = "plus"

    private val _isPlus = MutableStateFlow(false)
    val isPlus: StateFlow<Boolean> = _isPlus

    private val _packages = MutableStateFlow<List<Package>>(emptyList())
    val packages: StateFlow<List<Package>> = _packages

    val isAvailable: Boolean get() = BuildConfig.REVENUECAT_API_KEY.isNotBlank()
    private var configured = false

    /** The Firebase uid is the RevenueCat app user id, so Plus follows the account. */
    suspend fun start(context: Context, uid: String) {
        if (!isAvailable) return
        if (!configured) {
            Purchases.logLevel = LogLevel.WARN
            Purchases.configure(
                PurchasesConfiguration.Builder(context.applicationContext, BuildConfig.REVENUECAT_API_KEY)
                    .appUserID(uid)
                    .build()
            )
            Purchases.sharedInstance.updatedCustomerInfoListener =
                com.revenuecat.purchases.interfaces.UpdatedCustomerInfoListener { apply(it) }
            configured = true
        } else {
            runCatching { apply(Purchases.sharedInstance.awaitLogIn(uid).customerInfo) }
        }
        refresh()
    }

    fun signedOut() {
        _isPlus.value = false
        if (configured) Purchases.sharedInstance.logOut()
    }

    suspend fun refresh() {
        if (!configured) return
        runCatching { apply(Purchases.sharedInstance.awaitCustomerInfo()) }
        runCatching {
            _packages.value = Purchases.sharedInstance.awaitOfferings().current
                ?.availablePackages.orEmpty()
                .sortedBy { it.sortRank }
        }
    }

    /** Null when it worked or was cancelled, otherwise a message to show. */
    suspend fun purchase(activity: Activity, pkg: Package): String? {
        if (!configured) return "Apprch Plus isn’t available in this build yet."
        return try {
            apply(Purchases.sharedInstance.awaitPurchase(PurchaseParams.Builder(activity, pkg).build()).customerInfo)
            null
        } catch (e: Exception) {
            if (e.toString().contains("cancel", ignoreCase = true)) null
            else "Couldn’t finish the purchase. You haven’t been charged."
        }
    }

    suspend fun restore(): String? {
        if (!configured) return "Purchases aren’t set up in this build yet."
        return try {
            apply(Purchases.sharedInstance.awaitRestore())
            if (_isPlus.value) null else "No Apprch Plus purchase found for this Google account."
        } catch (e: Exception) {
            "Couldn’t restore purchases. Try again."
        }
    }

    private fun apply(info: CustomerInfo) {
        _isPlus.value = info.entitlements[ENTITLEMENT_ID]?.isActive == true
    }
}

private val Package.sortRank: Int
    get() = when (packageType) {
        PackageType.ANNUAL -> 0
        PackageType.MONTHLY -> 1
        PackageType.LIFETIME -> 2
        else -> 3
    }

val Package.periodLabel: String
    get() = when (packageType) {
        PackageType.ANNUAL -> "Yearly"
        PackageType.MONTHLY -> "Monthly"
        PackageType.LIFETIME -> "Lifetime"
        else -> product.title
    }

val Package.priceLabel: String
    get() = when (packageType) {
        PackageType.ANNUAL -> "${product.price.formatted} / year"
        PackageType.MONTHLY -> "${product.price.formatted} / month"
        PackageType.LIFETIME -> "${product.price.formatted} once"
        else -> product.price.formatted
    }

/** "14-day free trial" when the Play offer has a free phase. */
val Package.trialLabel: String?
    get() {
        val period = product.defaultOption?.freePhase?.billingPeriod ?: return null
        return when (period.unit) {
            Period.Unit.DAY -> "${period.value}-day free trial"
            Period.Unit.WEEK -> "${period.value * 7}-day free trial"
            Period.Unit.MONTH -> if (period.value == 1) "1-month free trial" else "${period.value}-month free trial"
            else -> "Free trial"
        }
    }
