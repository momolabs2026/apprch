package com.apprch.app.data

import com.apprch.app.model.Task
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.tasks.await

object TaskStore {
    private val owners = mutableMapOf<String, String?>()

    /** Removes the task and its log. Stickers keep their link until rewritten. */
    suspend fun delete(task: Task) {
        val db = FirebaseFirestore.getInstance()
        val events = db.collection("events")
            .whereEqualTo("groupId", task.groupId)
            .whereEqualTo("taskId", task.id)
            .get().await()
        events.documents.chunked(400).forEach { chunk ->
            val batch = db.batch()
            chunk.forEach { batch.delete(it.reference) }
            batch.commit().await()
        }
        db.collection("tasks").document(task.id).delete().await()
    }

    /** The group's owner, or null for older groups made before owners were saved. */
    suspend fun ownerUid(groupId: String): String? {
        if (owners.containsKey(groupId)) return owners[groupId]
        val owner = try {
            FirebaseFirestore.getInstance().collection("groups").document(groupId).get().await().getString("ownerUid")
        } catch (e: Exception) { null }
        owners[groupId] = owner
        return owner
    }

    /** Solo: always. Groups: the owner or the task's creator; anyone in older groups. Matches firestore.rules. */
    fun canDelete(task: Task, solo: Boolean, ownerUid: String?): Boolean {
        if (solo) return true
        val me = FirebaseAuth.getInstance().currentUser?.uid ?: return false
        return ownerUid == null || ownerUid == me || task.createdByUid == me
    }
}
