import * as admin from "firebase-admin";
import * as functions from "firebase-functions/v1";

admin.initializeApp();

import { isAuthorized, mergedExpiry, planFor, shouldRevoke } from "./plusWebhook";

const db = admin.firestore();
const messaging = admin.messaging();

function randomInviteCode(): string {
  const chars = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  return Array.from({ length: 6 }, () =>
    chars[Math.floor(Math.random() * chars.length)]
  ).join("");
}

export const createGroup = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError("unauthenticated", "Sign in first.");
  }

  const solo = data?.solo === true;
  const name = (data?.name as string | undefined)?.trim();
  if (!solo && !name) {
    throw new functions.https.HttpsError("invalid-argument", "Group name is required.");
  }

  const uid = context.auth.uid;
  const inviteCode = solo ? null : randomInviteCode();

  const groupRef = db.collection("groups").doc();
  await db.runTransaction(async (tx) => {
    tx.set(groupRef, {
      name: name || "Solo",
      solo,
      inviteCode,
      memberUids: [uid],
      ownerUid: uid,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    tx.set(
      db.collection("users").doc(uid),
      { groupId: groupRef.id, solo, displayName: context.auth!.token.name ?? "" },
      { merge: true }
    );
  });

  return { groupId: groupRef.id, inviteCode, solo };
});

/** Logs of the same task closer together than this are treated as one. Matches firestore.rules. */
const DUPLICATE_LOG_WINDOW_MS = 5000;

/** Free groups hold this many members. Keep in sync with firestore.rules and GroupStore.swift. */
const FREE_GROUP_MEMBER_LIMIT = 2;

/**
 * A group has Plus when its doc says so, or its owner has the `plus` custom claim.
 * TODO: a RevenueCat webhook should set the claim and the group flags. Nothing sets them yet.
 */
async function groupHasPlus(group: FirebaseFirestore.DocumentData | undefined): Promise<boolean> {
  if (group?.plus === true) return true;
  const ownerUid = group?.ownerUid as string | undefined;
  if (!ownerUid) return false;
  try {
    const owner = await admin.auth().getUser(ownerUid);
    return owner.customClaims?.plus === true;
  } catch {
    return false;
  }
}

export const joinGroup = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError("unauthenticated", "Sign in first.");
  }

  const inviteCode = data?.inviteCode as string | undefined;
  if (!inviteCode?.trim()) {
    throw new functions.https.HttpsError("invalid-argument", "Invite code is required.");
  }

  const uid = context.auth.uid;

  const snap = await db
    .collection("groups")
    .where("inviteCode", "==", inviteCode.trim().toUpperCase())
    .limit(1)
    .get();

  if (snap.empty) {
    throw new functions.https.HttpsError("not-found", "Invalid invite code.");
  }

  const groupDoc = snap.docs[0];
  const groupId = groupDoc.id;
  if (groupDoc.data()?.solo === true) {
    throw new functions.https.HttpsError(
      "failed-precondition",
      "This is a solo space and can’t be joined."
    );
  }

  await db.runTransaction(async (tx) => {
    // Free plan: a group holds 2 people. Apprch Plus groups (plus: true) have no cap.
    const fresh = await tx.get(groupDoc.ref);
    const members: string[] = fresh.data()?.memberUids ?? [];
    if (
      !members.includes(uid) &&
      members.length >= FREE_GROUP_MEMBER_LIMIT &&
      !(await groupHasPlus(fresh.data()))
    ) {
      throw new functions.https.HttpsError(
        "failed-precondition",
        "This group is full on the free plan."
      );
    }
    tx.update(groupDoc.ref, {
      memberUids: admin.firestore.FieldValue.arrayUnion(uid),
    });
    tx.set(
      db.collection("users").doc(uid),
      { groupId, solo: false, displayName: context.auth!.token.name ?? "" },
      { merge: true }
    );
  });

  return { groupId, solo: false };
});

export const logEvent = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError("unauthenticated", "Sign in first.");
  }

  const taskId = (data?.taskId ?? data?.triggerId) as string | undefined;
  const groupId = data?.groupId as string | undefined;
  if (!groupId || !taskId) {
    throw new functions.https.HttpsError(
      "invalid-argument",
      "groupId and taskId are required."
    );
  }

  const uid = context.auth.uid;

  const taskDoc = await db.collection("tasks").doc(taskId).get();
  if (!taskDoc.exists) {
    throw new functions.https.HttpsError("not-found", "Task not found.");
  }

  const task = taskDoc.data() ?? {};

  // A second log of the same task within 5 seconds is a double tap: keep the first one.
  const lastLogged = (task.lastLoggedAt as admin.firestore.Timestamp | undefined)?.toMillis();
  const counted = task.dailyTarget !== undefined && task.dailyTarget !== null;
  if (!counted && lastLogged !== undefined && Date.now() - lastLogged < DUPLICATE_LOG_WINDOW_MS) {
    return { sent: 0, duplicate: true };
  }

  if (task.groupId !== groupId) {
    throw new functions.https.HttpsError(
      "permission-denied",
      "This task is not part of your group."
    );
  }

  const groupDoc = await db.collection("groups").doc(groupId).get();
  if (!groupDoc.exists) {
    throw new functions.https.HttpsError("not-found", "Group not found.");
  }

  const memberUids: string[] = groupDoc.data()?.memberUids ?? [];
  if (!memberUids.includes(uid)) {
    throw new functions.https.HttpsError(
      "permission-denied",
      "You are not a member of this group."
    );
  }

  await Promise.all([
    db.collection("events").add({
      groupId,
      taskId,
      loggedByUid: uid,
      timestamp: admin.firestore.FieldValue.serverTimestamp(),
    }),
    taskDoc.ref.update({
      lastLoggedAt: admin.firestore.FieldValue.serverTimestamp(),
      lastLoggedByUid: uid,
      eventCount: admin.firestore.FieldValue.increment(1),
    }),
  ]);

  // The group is notified by onEventCreated, the same as for logs the apps write directly.
  return { logged: true };
});

/**
 * Every new log tells the rest of the group who did it: "Thomas logged 🗑️ Momo Litter".
 * The apps write logs straight to Firestore, so this trigger is what sends the push.
 */
export const onEventCreated = functions.firestore
  .document("events/{eventId}")
  .onCreate(async (snap) => {
    const event = snap.data();
    const groupId = event.groupId as string | undefined;
    const taskId = event.taskId as string | undefined;
    const uid = event.loggedByUid as string | undefined;
    if (!groupId || !taskId || !uid) return;
    await notifyGroupOfLog(groupId, taskId, uid);
  });

/** First name, or "Someone" when the profile has none. */
function firstName(displayName: unknown): string {
  const name = typeof displayName === "string" ? displayName.trim() : "";
  return name.split(/\s+/)[0] || "Someone";
}

async function notifyGroupOfLog(groupId: string, taskId: string, uid: string) {
  const [groupDoc, taskDoc, loggerDoc] = await Promise.all([
    db.collection("groups").doc(groupId).get(),
    db.collection("tasks").doc(taskId).get(),
    db.collection("users").doc(uid).get(),
  ]);
  if (!groupDoc.exists || !taskDoc.exists) return;
  if (groupDoc.data()?.solo === true) return;

  const task = taskDoc.data() ?? {};
  const memberUids: string[] = groupDoc.data()?.memberUids ?? [];
  const recipients = memberUids.filter((id) => id !== uid);
  if (recipients.length === 0) return;

  const who = firstName(loggerDoc.data()?.displayName);
  const taskLabel = `${task.icon ?? ""} ${task.name ?? "a task"}`.trim();
  const notificationTitle = `${who} logged ${taskLabel}`;
  const notificationBody =
    (task.notificationMessage as string | undefined)?.trim() ||
    (groupDoc.data()?.name as string | undefined) ||
    "Apprch";

  const userDocs = await Promise.all(
    recipients.map((id) => db.collection("users").doc(id).get())
  );
  const tokens: string[] = userDocs.flatMap(
    (doc) => (doc.data()?.fcmTokens ?? []) as string[]
  );
  if (tokens.length === 0) return;

  const staleTokens: string[] = [];
  for (const chunk of chunkArray(tokens, 500)) {
    const response = await messaging.sendEachForMulticast({
      tokens: chunk,
      notification: { title: notificationTitle, body: notificationBody },
      // Lets the apps show who did it and open the right task.
      data: { taskId, groupId, loggedByUid: uid, loggedByName: who },
      apns: { payload: { aps: { sound: "default", "thread-id": `task-${taskId}` } } },
      android: { notification: { sound: "default", tag: `task-${taskId}` } },
    });
    response.responses.forEach((res, i) => {
      if (!res.success && res.error?.code === "messaging/registration-token-not-registered") {
        staleTokens.push(chunk[i]);
      }
    });
  }

  if (staleTokens.length > 0) {
    await Promise.all(
      userDocs.map((doc) => {
        const stale = staleTokens.filter((t) => (doc.data()?.fcmTokens ?? []).includes(t));
        if (stale.length === 0) return Promise.resolve();
        return doc.ref.update({ fcmTokens: admin.firestore.FieldValue.arrayRemove(...stale) });
      })
    );
  }
}

function chunkArray<T>(arr: T[], size: number): T[][] {
  const chunks: T[][] = [];
  for (let i = 0; i < arr.length; i += size) {
    chunks.push(arr.slice(i, i + size));
  }
  return chunks;
}

/**
 * RevenueCat → Apprch Plus. Set this URL as the webhook in RevenueCat, with the Authorization
 * header equal to the REVENUECAT_WEBHOOK_SECRET secret:
 *   firebase functions:secrets:set REVENUECAT_WEBHOOK_SECRET
 * Keeps users/{uid}.plus, the `plus` custom claim and `plus` on the groups they own in sync.
 * Safe to receive the same event twice (handled ids are kept in revenuecatEvents).
 */
export const revenuecatWebhook = functions
  .runWith({ secrets: ["REVENUECAT_WEBHOOK_SECRET"] })
  .https.onRequest(async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).send("POST only");
      return;
    }
    if (!isAuthorized(req.get("Authorization"), process.env.REVENUECAT_WEBHOOK_SECRET)) {
      res.status(401).send("Unauthorized");
      return;
    }

    const plan = planFor(req.body);
    if (plan.action === "ignore") {
      res.status(200).json({ ok: true, ignored: plan.reason });
      return;
    }

    const userRef = db.collection("users").doc(plan.uid);
    const eventRef = db.collection("revenuecatEvents").doc(plan.eventId);
    const plusNow = await db.runTransaction(async (tx) => {
      const [seen, user] = await Promise.all([tx.get(eventRef), tx.get(userRef)]);
      const data = user.data() ?? {};
      const stored = data.plusExpiresAt as admin.firestore.Timestamp | null | undefined;
      const storedMs = stored === undefined ? undefined : stored === null ? null : stored.toMillis();
      if (seen.exists) return data.plus === true;

      let plus: boolean;
      let expiresMs: number | null | undefined;
      if (plan.action === "grant") {
        plus = true;
        expiresMs = mergedExpiry(data.plus === true ? storedMs : undefined, plan.expiresAtMs);
      } else {
        plus = !shouldRevoke(data.plus === true ? storedMs : undefined, plan.expiresAtMs, Date.now());
        expiresMs = storedMs;
      }
      tx.set(
        userRef,
        {
          plus,
          plusExpiresAt:
            expiresMs === undefined || expiresMs === null
              ? null
              : admin.firestore.Timestamp.fromMillis(expiresMs),
          plusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
      tx.set(eventRef, {
        uid: plan.uid,
        action: plan.action,
        handledAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return plus;
    });

    // Same end state every time, so these are safe to repeat.
    const owned = await db.collection("groups").where("ownerUid", "==", plan.uid).get();
    await Promise.all(owned.docs.map((doc) => doc.ref.update({ plus: plusNow })));
    try {
      const user = await admin.auth().getUser(plan.uid);
      await admin.auth().setCustomUserClaims(plan.uid, { ...(user.customClaims ?? {}), plus: plusNow });
    } catch (error) {
      functions.logger.warn("Couldn't set the plus claim", { uid: plan.uid, error: String(error) });
    }

    res.status(200).json({ ok: true, uid: plan.uid, plus: plusNow, groups: owned.size });
  });
