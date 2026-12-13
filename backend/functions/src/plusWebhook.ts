/**
 * RevenueCat webhook logic, kept free of Firebase so it can be unit tested.
 * The HTTPS function in index.ts uses it to keep `plus` in sync on users and the groups they own.
 */
import { timingSafeEqual } from "crypto";

export const PLUS_ENTITLEMENT = "plus";

const GRANT_TYPES = new Set([
  "INITIAL_PURCHASE",
  "RENEWAL",
  "UNCANCELLATION",
  "PRODUCT_CHANGE",
  "NON_RENEWING_PURCHASE",
]);
const REVOKE_TYPES = new Set(["EXPIRATION"]);

export interface RevenueCatEvent {
  id?: string;
  type?: string;
  app_user_id?: string;
  original_app_user_id?: string;
  aliases?: string[];
  entitlement_ids?: string[] | null;
  entitlement_id?: string | null;
  expiration_at_ms?: number | null;
  event_timestamp_ms?: number;
  product_id?: string;
}

export type WebhookPlan =
  | { action: "ignore"; reason: string }
  | { action: "grant"; eventId: string; uid: string; expiresAtMs: number | null }
  | { action: "revoke"; eventId: string; uid: string; expiresAtMs: number | null };

/** RevenueCat sends the Authorization header you set in its dashboard, verbatim. */
export function isAuthorized(header: string | undefined, secret: string | undefined): boolean {
  if (!header || !secret) return false;
  const given = header.replace(/^Bearer\s+/i, "").trim();
  const expected = secret.trim();
  const a = Buffer.from(given);
  const b = Buffer.from(expected);
  return a.length === b.length && timingSafeEqual(a, b);
}

function touchesPlus(event: RevenueCatEvent): boolean {
  const ids = event.entitlement_ids ?? (event.entitlement_id ? [event.entitlement_id] : null);
  // Older payloads may leave entitlements out; Apprch only sells Plus, so treat that as Plus.
  return ids === null || ids.includes(PLUS_ENTITLEMENT);
}

/** The Firebase uid: the app user id, skipping RevenueCat's anonymous ids. */
function firebaseUid(event: RevenueCatEvent): string | null {
  const candidates = [event.app_user_id, event.original_app_user_id, ...(event.aliases ?? [])];
  return candidates.find((id): id is string => !!id && !id.startsWith("$RCAnonymousID:")) ?? null;
}

export function planFor(body: unknown): WebhookPlan {
  const event = (body as { event?: RevenueCatEvent } | null)?.event;
  if (!event?.type) return { action: "ignore", reason: "no event" };
  if (!event.id) return { action: "ignore", reason: "no event id" };
  if (!GRANT_TYPES.has(event.type) && !REVOKE_TYPES.has(event.type)) {
    return { action: "ignore", reason: `type ${event.type}` };
  }
  if (!touchesPlus(event)) return { action: "ignore", reason: "not the plus entitlement" };
  const uid = firebaseUid(event);
  if (!uid) return { action: "ignore", reason: "anonymous user" };
  const expiresAtMs = event.expiration_at_ms ?? null;
  return GRANT_TYPES.has(event.type)
    ? { action: "grant", eventId: event.id, uid, expiresAtMs }
    : { action: "revoke", eventId: event.id, uid, expiresAtMs };
}

/**
 * After a grant, the later of what we had and what this event says. Null means no end date
 * (lifetime), which always wins. Keeps out-of-order webhooks from shortening Plus.
 */
export function mergedExpiry(storedMs: number | null | undefined, eventMs: number | null): number | null {
  if (storedMs === null || eventMs === null) return null;
  if (storedMs === undefined) return eventMs;
  return Math.max(storedMs, eventMs);
}

/**
 * An EXPIRATION only turns Plus off when nothing else keeps it on: no lifetime purchase,
 * and no later renewal or purchase that pushed the end date past this one.
 */
export function shouldRevoke(
  storedMs: number | null | undefined,
  eventMs: number | null,
  nowMs: number
): boolean {
  if (storedMs === null) return false; // lifetime
  if (storedMs === undefined) return true;
  const end = eventMs ?? nowMs;
  return storedMs <= Math.max(end, nowMs);
}
