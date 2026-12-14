package com.apprch.app.plus

/** What needs Apprch Plus. Logging tasks is always free. Same rules as iOS (PlusRules.swift). */
enum class PlusFeature { MoreMembers, MoreGroups, MoreViews, FullHistory, CsvExport, MoreWidgets, PersonSplit }

object PlusRules {
    /** The one place that says what needs Plus. Everything else is free for everyone. */
    val plusFeatures: Set<PlusFeature> = setOf(PlusFeature.MoreMembers, PlusFeature.MoreGroups)

    fun needsPlus(feature: PlusFeature): Boolean = feature in plusFeatures

    fun isAvailable(feature: PlusFeature, userHasPlus: Boolean): Boolean = userHasPlus || !needsPlus(feature)

    /** Matches firestore.rules and the joinGroup function. */
    const val FREE_MEMBER_LIMIT = 2
    const val FREE_GROUP_LIMIT = 1
    const val FREE_HISTORY_DAYS = 90
    const val FREE_TASK_WIDGET_LIMIT = 1

    fun canAddMember(currentMembers: Int, groupHasPlus: Boolean, userHasPlus: Boolean): Boolean =
        !needsPlus(PlusFeature.MoreMembers) || groupHasPlus || userHasPlus || currentMembers < FREE_MEMBER_LIMIT

    fun canAddGroup(currentGroups: Int, userHasPlus: Boolean): Boolean =
        !needsPlus(PlusFeature.MoreGroups) || userHasPlus || currentGroups < FREE_GROUP_LIMIT

    fun canAddTaskWidget(currentTaskWidgets: Int, userHasPlus: Boolean): Boolean =
        !needsPlus(PlusFeature.MoreWidgets) || userHasPlus || currentTaskWidgets < FREE_TASK_WIDGET_LIMIT

    fun historyWeeks(userHasPlus: Boolean): Int = if (isAvailable(PlusFeature.FullHistory, userHasPlus)) 53 else (FREE_HISTORY_DAYS + 6) / 7
}

/** Thrown when a free account hits a Plus limit, so the screen can offer the paywall. */
class PlusRequiredException(val feature: PlusFeature, message: String) : Exception(message)
