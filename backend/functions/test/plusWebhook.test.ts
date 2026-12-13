// Run: cd backend/functions && npm test
import { strict as assert } from "assert";
import { test } from "node:test";
import { isAuthorized, mergedExpiry, planFor, shouldRevoke } from "../src/plusWebhook";

const DAY = 86_400_000;
const now = Date.UTC(2026, 11, 13);

function payload(type: string, extra: Record<string, unknown> = {}) {
  return {
    api_version: "1.0",
    event: {
      id: `evt-${type}`,
      type,
      app_user_id: "firebaseUid123",
      original_app_user_id: "firebaseUid123",
      aliases: ["firebaseUid123"],
      entitlement_ids: ["plus"],
      product_id: "apprch_plus_monthly",
      expiration_at_ms: now + 30 * DAY,
      event_timestamp_ms: now,
      ...extra,
    },
  };
}

test("authorization", () => {
  assert.equal(isAuthorized("s3cret", "s3cret"), true);
  assert.equal(isAuthorized("Bearer s3cret", "s3cret"), true);
  assert.equal(isAuthorized("wrong", "s3cret"), false);
  assert.equal(isAuthorized(undefined, "s3cret"), false);
  assert.equal(isAuthorized("s3cret", undefined), false);
});

test("purchases and renewals grant Plus", () => {
  for (const type of ["INITIAL_PURCHASE", "RENEWAL", "UNCANCELLATION", "PRODUCT_CHANGE", "NON_RENEWING_PURCHASE"]) {
    const plan = planFor(payload(type));
    assert.equal(plan.action, "grant", type);
    if (plan.action === "grant") {
      assert.equal(plan.uid, "firebaseUid123");
      assert.equal(plan.expiresAtMs, now + 30 * DAY);
    }
  }
});

test("lifetime purchase has no end date", () => {
  const plan = planFor(payload("NON_RENEWING_PURCHASE", { expiration_at_ms: null, product_id: "apprch_plus_lifetime" }));
  assert.equal(plan.action === "grant" && plan.expiresAtMs, null);
});

test("expiration revokes", () => {
  assert.equal(planFor(payload("EXPIRATION", { expiration_at_ms: now })).action, "revoke");
});

test("other events, other entitlements and anonymous users are ignored", () => {
  assert.equal(planFor(payload("CANCELLATION")).action, "ignore"); // still active until it expires
  assert.equal(planFor(payload("BILLING_ISSUE")).action, "ignore");
  assert.equal(planFor(payload("TEST")).action, "ignore");
  assert.equal(planFor(payload("RENEWAL", { entitlement_ids: ["other"] })).action, "ignore");
  assert.equal(
    planFor(payload("RENEWAL", { app_user_id: "$RCAnonymousID:abc", original_app_user_id: "$RCAnonymousID:abc", aliases: [] })).action,
    "ignore"
  );
  assert.equal(planFor({}).action, "ignore");
  assert.equal(planFor(null).action, "ignore");
});

test("an anonymous id falls back to the Firebase alias", () => {
  const plan = planFor(payload("INITIAL_PURCHASE", { app_user_id: "$RCAnonymousID:abc" }));
  assert.equal(plan.action === "grant" && plan.uid, "firebaseUid123");
});

test("expiry only ever moves later on a grant", () => {
  assert.equal(mergedExpiry(undefined, now), now);
  assert.equal(mergedExpiry(now + DAY, now), now + DAY); // late, out-of-order webhook
  assert.equal(mergedExpiry(now, now + DAY), now + DAY);
  assert.equal(mergedExpiry(null, now), null); // lifetime stays
  assert.equal(mergedExpiry(now, null), null);
});

test("expiration keeps Plus when something else is still active", () => {
  assert.equal(shouldRevoke(now, now, now), true);
  assert.equal(shouldRevoke(undefined, now, now), true);
  assert.equal(shouldRevoke(null, now, now), false); // has lifetime
  assert.equal(shouldRevoke(now + 30 * DAY, now, now), false); // renewed or bought again since
});
