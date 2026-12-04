/*
 * Who may cancel a carton (owner rule, 2026-12-04): a WRITE Grant in the area.
 * No database: people.canAct / people.canActWithinOrgUnit are replaced by stubs
 * that model the Grant paths honestly (ltree-style prefix containment), and the
 * arguments they receive are asserted, so `write: true` cannot be dropped.
 */

const test = require('node:test');
const assert = require('node:assert');

const people = require('../src/modules/people');
const { mayCancelCartons } = require('../src/modules/production/output-routes');

// Section 'a.s1' holds Area 'a.s1.x'; 'a.s2' is a sibling Section.
const SECTION = 'a.s1';
const underOrEqual = (child, parent) => child === parent || child.startsWith(`${parent}.`);

const GRANTS = {
  1: [{ path: 'a.s1.x', write: true }],
  2: [{ path: 'a.s2', write: true }],
  3: [{ path: 'a.s1.x', write: false }],
  4: [{ path: 'a.s1', write: true }]
};

test('mayCancelCartons asks the write question by the Account kind', async (t) => {
  const calls = [];
  t.mock.method(people, 'canActWithinOrgUnit', async ({ account, orgUnitId, write }) => {
    calls.push(['within', write]);
    return GRANTS[account.id].some(
      (g) => (!write || g.write) && (underOrEqual(orgUnitId, g.path) || underOrEqual(g.path, orgUnitId))
    );
  });
  t.mock.method(people, 'canAct', async ({ account, orgUnitId, write }) => {
    calls.push(['canAct', write]);
    return GRANTS[account.id].some((g) => (!write || g.write) && underOrEqual(orgUnitId, g.path));
  });
  const linked = (id) => ({ id, employeeId: '10' });

  assert.strictEqual(await mayCancelCartons(linked(1), SECTION), true, 'write Grant at an Area inside');
  assert.strictEqual(await mayCancelCartons(linked(2), SECTION), false, 'write Grant at a sibling Section');
  assert.strictEqual(await mayCancelCartons(linked(3), SECTION), false, 'read-only Grant inside');
  assert.strictEqual(await mayCancelCartons(linked(4), SECTION), true, 'write Grant at the Section');
  assert.deepStrictEqual(calls, [['within', true], ['within', true], ['within', true], ['within', true]]);

  calls.length = 0;
  // Unlinked: the Section rule, canAct with write: true — an Area Grant is not enough.
  assert.strictEqual(await mayCancelCartons({ id: 1, employeeId: null }, SECTION), false);
  assert.strictEqual(await mayCancelCartons({ id: 4 }, SECTION), true);
  assert.deepStrictEqual(calls, [['canAct', true], ['canAct', true]]);
});
