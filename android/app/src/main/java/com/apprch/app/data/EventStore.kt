package com.apprch.app.data

import com.apprch.app.ApprchApplication
import com.apprch.app.model.dayKey
import com.apprch.app.model.startOfDay
import com.apprch.app.widget.WidgetSnapshotSync
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.tasks.await
import java.util.Date

/** What a log attempt did. */
enum class LogResult { Logged, AlreadyLogged }

object EventStore {
    /** A second log of the same task this soon is a double tap. Matches firestore.rules. */
    private const val DUPLICATE_WINDOW_MS = 5_000L
    private val lastClaims = mutableMapOf<String, Long>()

    /** countUp: an in-app +1 on a counted goal, where quick repeat taps are on purpose. */
    suspend fun log(taskId: String, groupId: String, countUp: Boolean = false): LogResult {
        val now = System.currentTimeMillis()
        synchronized(lastClaims) {
            val previous = lastClaims[taskId]
            if (!countUp && previous != null && now - previous < DUPLICATE_WINDOW_MS) {
                return LogResult.AlreadyLogged
            }
            lastClaims[taskId] = now
        }
        val uid = FirebaseAuth.getInstance().currentUser?.uid
            ?: throw IllegalStateException("Please sign in again.")
        val db = FirebaseFirestore.getInstance()
        val taskRef = db.collection("tasks").document(taskId)
        val snapshot = taskRef.get().await()
        if (!snapshot.exists() || snapshot.getString("groupId") != groupId) {
            throw IllegalStateException("This task isn’t available.")
        }

        val batch = db.batch()
        batch.set(
            db.collection("events").document(),
            mapOf(
                "groupId" to groupId,
                "taskId" to taskId,
                "loggedByUid" to uid,
                "timestamp" to FieldValue.serverTimestamp()
            )
        )
        val update = mutableMapOf<String, Any>(
            "lastLoggedAt" to FieldValue.serverTimestamp(),
            "lastLoggedByUid" to uid,
            "eventCount" to FieldValue.increment(1)
        )
        if (snapshot.get("dailyTarget") != null) {
            val today = dayKey()
            update["countDay"] = today
            update["countToday"] =
                if (snapshot.getString("countDay") == today) FieldValue.increment(1) else 1
        }
        batch.update(taskRef, update)
        try {
            batch.commit().await()
        } catch (e: Exception) {
            // The rules turn away a second log within 5 seconds (two people tapping at once).
            // The task is logged either way, by whoever was first.
            if (loggedMomentsAgo(taskRef)) return LogResult.AlreadyLogged
            synchronized(lastClaims) { lastClaims.remove(taskId) }
            throw e
        }
        WidgetSnapshotSync.refreshTask(ApprchApplication.appContext, taskId, groupId)
        return LogResult.Logged
    }

    private suspend fun loggedMomentsAgo(taskRef: com.google.firebase.firestore.DocumentReference): Boolean {
        val last = runCatching {
            taskRef.get(com.google.firebase.firestore.Source.SERVER).await().getTimestamp("lastLoggedAt")?.toDate()
        }.getOrNull() ?: return false
        return System.currentTimeMillis() - last.time < DUPLICATE_WINDOW_MS + 5_000L
    }

    /** Null when it undid today's log. Counted goals always count up one. */
    suspend fun toggleToday(
        taskId: String,
        groupId: String,
        currentlyComplete: Boolean,
        counted: Boolean = false
    ): LogResult? {
        if (counted) return log(taskId, groupId, countUp = true)
        if (currentlyComplete) {
            undoToday(taskId, groupId)
            return null
        }
        return log(taskId, groupId)
    }

    /** Counted goals: takes back the latest log from today, one at a time. */
    suspend fun undoOne(taskId: String, groupId: String) {
        FirebaseAuth.getInstance().currentUser
            ?: throw IllegalStateException("Please sign in again.")
        val db = FirebaseFirestore.getInstance()
        val taskRef = db.collection("tasks").document(taskId)
        val snapshot = taskRef.get().await()
        if (!snapshot.exists() || snapshot.getString("groupId") != groupId) {
            throw IllegalStateException("This task isn’t available.")
        }
        val sorted = db.collection("events")
            .whereEqualTo("groupId", groupId)
            .whereEqualTo("taskId", taskId)
            .get().await().documents
            .sortedByDescending { it.getTimestamp("timestamp")?.toDate()?.time ?: Long.MAX_VALUE }
        val latest = sorted.firstOrNull() ?: return
        val latestDate = latest.getTimestamp("timestamp")?.toDate() ?: Date()
        if (latestDate.before(startOfDay())) return

        val batch = db.batch()
        batch.delete(latest.reference)
        val update = mutableMapOf<String, Any>("eventCount" to FieldValue.increment(-1))
        if (snapshot.getString("countDay") == dayKey()) {
            update["countToday"] = maxOf(0, (snapshot.getLong("countToday") ?: 1L).toInt() - 1)
        }
        val previous = sorted.getOrNull(1)
        update["lastLoggedAt"] = previous?.getTimestamp("timestamp") ?: FieldValue.delete()
        update["lastLoggedByUid"] = previous?.getString("loggedByUid") ?: FieldValue.delete()
        batch.update(taskRef, update)
        batch.commit().await()
        synchronized(lastClaims) { lastClaims.remove(taskId) }
        WidgetSnapshotSync.refreshTask(ApprchApplication.appContext, taskId, groupId)
    }

    suspend fun undoToday(taskId: String, groupId: String) {
        FirebaseAuth.getInstance().currentUser
            ?: throw IllegalStateException("Please sign in again.")
        val db = FirebaseFirestore.getInstance()
        val taskRef = db.collection("tasks").document(taskId)
        val snapshot = taskRef.get().await()
        if (!snapshot.exists() || snapshot.getString("groupId") != groupId) {
            throw IllegalStateException("This task isn’t available.")
        }

        val events = db.collection("events")
            .whereEqualTo("groupId", groupId)
            .whereEqualTo("taskId", taskId)
            .get()
            .await()

        val start = startOfDay()
        val today = mutableListOf<com.google.firebase.firestore.DocumentSnapshot>()
        val earlier = mutableListOf<com.google.firebase.firestore.DocumentSnapshot>()
        for (doc in events.documents) {
            val timestamp = doc.getTimestamp("timestamp")
            if (timestamp == null || !timestamp.toDate().before(start)) {
                today += doc
            } else {
                earlier += doc
            }
        }

        val latestEarlier = earlier.maxByOrNull {
            (it.getTimestamp("timestamp")?.toDate() ?: Date(0)).time
        }

        val batch = db.batch()
        today.forEach { batch.delete(it.reference) }

        val currentCount = (snapshot.getLong("eventCount") ?: events.size().toLong()).toInt()
        val update = mutableMapOf<String, Any>(
            "eventCount" to maxOf(0, currentCount - today.size)
        )
        if (snapshot.get("dailyTarget") != null) update["countToday"] = 0
        if (latestEarlier != null) {
            latestEarlier.getTimestamp("timestamp")?.let { update["lastLoggedAt"] = it }
            (latestEarlier.getString("loggedByUid") ?: latestEarlier.getString("triggeredByUid"))
                ?.let { update["lastLoggedByUid"] = it }
        } else {
            update["lastLoggedAt"] = FieldValue.delete()
            update["lastLoggedByUid"] = FieldValue.delete()
        }
        batch.update(taskRef, update)
        batch.commit().await()
        synchronized(lastClaims) { lastClaims.remove(taskId) }
        WidgetSnapshotSync.refreshTask(ApprchApplication.appContext, taskId, groupId)
    }

    fun userFacingMessage(error: Throwable): String {
        val text = error.localizedMessage.orEmpty()
        if (text.contains("permission", ignoreCase = true) ||
            text.contains("unauthenticated", ignoreCase = true)
        ) {
            return "Couldn’t log this. Check that you’re signed in and try again."
        }
        return text.ifBlank { "Couldn’t log this. Try again." }
    }
}
