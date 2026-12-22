const test = require('node:test');
const assert = require('node:assert');
const { plantDate, shiftInstanceFor, isClaimWindowOpen } = require('../src/modules/production/sap-claim-time');

// Day shift 06:00-14:00, night 22:00-06:00 (belongs to the day it starts), plant time (UTC+7).
const shifts = [
  { id: 1, productionDate: '2026-12-21', startsAt: '2026-12-20T23:00:00Z', endsAt: '2026-12-21T07:00:00Z' },
  { id: 2, productionDate: '2026-12-21', startsAt: '2026-12-21T15:00:00Z', endsAt: '2026-12-21T23:00:00Z' },
  { id: 3, productionDate: '2026-12-22', startsAt: '2026-12-21T23:00:00Z', endsAt: '2026-12-22T07:00:00Z' }
];

test('plantDate gives the Asia/Ho_Chi_Minh date', () => {
  assert.strictEqual(plantDate('2026-12-15T19:30:00Z'), '2026-12-16');
  assert.strictEqual(plantDate('2026-12-15T16:59:00Z'), '2026-12-15');
});

test('a declared instant is filed on the shift_instance covering it, else unfiled', () => {
  assert.strictEqual(shiftInstanceFor('2026-12-21T01:00:00Z', shifts).id, 1);
  assert.strictEqual(shiftInstanceFor('2026-12-21T07:00:00Z', shifts), null);
  assert.strictEqual(shiftInstanceFor('2026-12-21T23:00:00Z', shifts).id, 3);
  assert.strictEqual(shiftInstanceFor('2026-12-21T01:00:00Z', [{ ...shifts[0], status: 'cancelled' }]), null);
});

// Mon-Fri Production days, 7-18 Dec plus 21-24 Dec.
const days = ['2026-12-07', '2026-12-08', '2026-12-09', '2026-12-10', '2026-12-11',
  '2026-12-14', '2026-12-15', '2026-12-16', '2026-12-17', '2026-12-18', '2026-12-21', '2026-12-22', '2026-12-23', '2026-12-24'];
// 08:00 plant time on a date = 01:00Z.
const at = (date, hhmm = '01:00') => `${date}T${hhmm}:00Z`;
const open = (loaded, now) => isClaimWindowOpen({ loadedAt: at(loaded), now: at(now), productionDays: days });

test('the load day is day 1 and the window closes after the third Production day', () => {
  assert.strictEqual(open('2026-12-15', '2026-12-15'), true);
  assert.strictEqual(open('2026-12-15', '2026-12-17'), true);
  assert.strictEqual(open('2026-12-15', '2026-12-18'), false);
});

test('a Friday to Sunday load arriving Monday is open Mon, Tue, Wed and closed Thursday', () => {
  assert.strictEqual(open('2026-12-21', '2026-12-21'), true);
  assert.strictEqual(open('2026-12-21', '2026-12-23'), true);
  assert.strictEqual(open('2026-12-21', '2026-12-24'), false);
});

test('weekends are not Production days: a Thursday load is still open the next Monday', () => {
  assert.strictEqual(open('2026-12-17', '2026-12-21'), true);
  assert.strictEqual(open('2026-12-17', '2026-12-22'), false);
});

test('a load on a non-working day counts from the next Production day', () => {
  assert.strictEqual(open('2026-12-19', '2026-12-23'), true);
  assert.strictEqual(open('2026-12-19', '2026-12-24'), false);
});

test('the window is not open before the load, and the end of the plant day is respected', () => {
  assert.strictEqual(open('2026-12-22', '2026-12-21'), false);
  // 2026-12-23T17:30Z is already 24 Dec 00:30 plant time: Thursday, day 4 of a Monday load.
  assert.strictEqual(isClaimWindowOpen({ loadedAt: at('2026-12-21'), now: '2026-12-23T17:30:00Z', productionDays: days }), false);
});
