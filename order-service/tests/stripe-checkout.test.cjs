const { test } = require('node:test');
const assert = require('node:assert/strict');
// Never initialize a live client during tests.
process.env.CHECKOUT_MODE = 'stripe';
process.env.STRIPE_SECRET_KEY = 'sk_live_test_ignored';
process.env.STRIPE_WEBHOOK_SECRET = 'whsec_fake';
const { matchesOrder, stripe, canCancelExpired } = require('../dist/utils/stripeCheckout');

const order = { id: 'order1', total: 19.99, paymentMethod: 'stripe', inventoryReserved: true, checkoutSessionId: 'cs_test_abc' };
const session = { id: 'cs_test_abc', livemode: false, mode: 'payment', metadata: { orderId: 'order1' }, client_reference_id: 'order1', currency: 'usd', amount_total: 1999 };

test('live keys never enable Stripe', () => assert.equal(stripe, null));
test('matching test Checkout session accepted', () => assert.equal(matchesOrder(session, order), true));
for (const [name, change] of Object.entries({
  'live session': { livemode: true }, 'wrong amount': { amount_total: 2000 },
  'wrong currency': { currency: 'eur' }, 'wrong session': { id: 'cs_test_other' },
  'wrong metadata': { metadata: { orderId: 'other' } }, 'wrong reference': { client_reference_id: 'other' },
  'wrong mode': { mode: 'subscription' },
})) test(`rejects ${name}`, () => assert.equal(matchesOrder({ ...session, ...change }, order), false));
test('rejects demo order', () => assert.equal(matchesOrder(session, { ...order, paymentMethod: 'demo' }), false));
test('rejects unreserved order', () => assert.equal(matchesOrder(session, { ...order, inventoryReserved: false }), false));

const pending = { ...order, status: 'pending', paidAt: null };
const expired = { ...session, status: 'expired', payment_status: 'unpaid' };
test('permits cancellation only for matching expired unpaid session', () => assert.equal(canCancelExpired(expired, pending), true));
test('allows cancelled order retry for inventory release', () => assert.equal(canCancelExpired(expired, { ...pending, status: 'cancelled' }), true));
test('does not cancel open session', () => assert.equal(canCancelExpired({ ...expired, status: 'open' }, pending), false));
test('does not cancel complete session', () => assert.equal(canCancelExpired({ ...expired, status: 'complete' }, pending), false));
test('does not cancel paid session', () => assert.equal(canCancelExpired({ ...expired, payment_status: 'paid' }, pending), false));
test('does not cancel previously paid local order', () => assert.equal(canCancelExpired(expired, { ...pending, paidAt: new Date() }), false));
test('does not cancel confirmed order', () => assert.equal(canCancelExpired(expired, { ...pending, status: 'confirmed' }), false));
