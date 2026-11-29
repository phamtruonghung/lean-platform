/*
 * The pure half of the roster importer: CSV parsing, name splitting, the
 * position mappings and every reason validateRow refuses a row. No database.
 * All names here are synthetic.
 */

const test = require('node:test');
const assert = require('node:assert');
const {
  parseCsv, splitName, validateRow, POSITION_TO_JOB_ROLE, POSITION_TO_DEPARTMENT,
  jobRoleForPosition, departmentForPosition, EMPLOYMENT_TYPES, COLUMNS
} = require('../scripts/lib/roster-import');

const HEADER = COLUMNS.join(',');

function goodRow(overrides = {}) {
  return {
    employee_no: 'T-ROSTER-001', first_name: 'Nguyễn Văn', last_name: 'Ánh', display: 'Nguyễn Văn Ánh',
    position: 'Production Operator', job_role: 'operator', org_unit: 'Production',
    employment_type: 'permanent', hired_on: '', effective_from: '2026-12-01', ...overrides
  };
}

test('parseCsv reads a BOM, CRLF line endings and diacritics', () => {
  const text = `﻿${HEADER}\r\nT-1,Trần Thị,Hạnh,Trần Thị Hạnh,Quality Inspector,quality-inspector,Quality,permanent,,2026-12-01\r\n\r\n`;
  const rows = parseCsv(text);
  assert.strictEqual(rows.length, 1);
  assert.strictEqual(rows[0].employee_no, 'T-1');
  assert.strictEqual(rows[0].display, 'Trần Thị Hạnh');
  assert.strictEqual(rows[0].hired_on, '');
  assert.strictEqual(rows[0].effective_from, '2026-12-01');
});

test('parseCsv reads LF endings too and an empty file as no rows', () => {
  assert.strictEqual(parseCsv(`${HEADER}\nA,b,c,b c,p,r,o,permanent,,2026-01-01\n`).length, 1);
  assert.deepStrictEqual(parseCsv(''), []);
});

test('splitName: one, two and four words, whitespace collapsed', () => {
  assert.deepStrictEqual(splitName('Linh'), { firstName: '', lastName: 'Linh' });
  assert.deepStrictEqual(splitName('Lê Hùng'), { firstName: 'Lê', lastName: 'Hùng' });
  assert.deepStrictEqual(splitName('Phạm  Thị   Thu Hà'), { firstName: 'Phạm Thị Thu', lastName: 'Hà' });
  assert.deepStrictEqual(splitName('  Đỗ Quốc  Việt '), { firstName: 'Đỗ Quốc', lastName: 'Việt' });
});

test('every position maps to a job role and a department, case-insensitively', () => {
  const expected = {
    'Production Operator': ['operator', 'Production'],
    'Production Team Leader': ['production-team-leader', 'Production'],
    'Production Shift Supervisor': ['production-shift-supervisor', 'Production'],
    'Quality Inspector': ['quality-inspector', 'Quality'],
    'Quality Team Leader': ['quality-team-leader', 'Quality'],
    'Maintenance Operator': ['maintenance-operator', 'Maintenance'],
    'Maintenance Team leader': ['maintenance-team-leader', 'Maintenance'],
    'Warehouse Operator': ['warehouse-operator', 'Warehouse'],
    'Warehouse Team Leader': ['warehouse-team-leader', 'Warehouse'],
    'Cleaning Operator': ['cleaning-operator', 'Cleaning'],
    'Maintenance warehouse staff': ['maintenance-warehouse-staff', 'Maintenance']
  };
  assert.strictEqual(Object.keys(POSITION_TO_JOB_ROLE).length, 11);
  assert.strictEqual(Object.keys(POSITION_TO_DEPARTMENT).length, 11);
  for (const [position, [role, department]] of Object.entries(expected)) {
    assert.strictEqual(jobRoleForPosition(position), role, position);
    assert.strictEqual(departmentForPosition(position), department, position);
  }
  assert.strictEqual(jobRoleForPosition('Dancer'), undefined);
});

test('the employment types are the ones the app knows', () => {
  assert.deepStrictEqual(EMPLOYMENT_TYPES, ['permanent', 'temporary', 'agency', 'contractor', 'apprentice']);
});

test('validateRow accepts a good row, including "Team leader" casing', () => {
  assert.deepStrictEqual(validateRow(goodRow()), []);
  assert.deepStrictEqual(validateRow(goodRow({
    first_name: 'Hồ', last_name: 'Minh', display: 'Hồ Minh', position: 'Maintenance Team leader',
    job_role: 'maintenance-team-leader', org_unit: 'Maintenance', hired_on: '2025-03-04'
  })), []);
});

test('validateRow refuses when first + last is not display, byte for byte', () => {
  const problems = validateRow(goodRow({ display: 'Nguyễn Văn Anh' }));
  assert.ok(problems.some((p) => p.includes('does not equal display')));
});

test('validateRow compares NFC on both sides but does not rewrite the value', () => {
  const decomposed = 'Nguyễn Văn'.normalize('NFD');
  assert.deepStrictEqual(validateRow(goodRow({ first_name: decomposed })), []);
});

test('validateRow refuses when display splits differently from first/last', () => {
  const problems = validateRow(goodRow({ first_name: 'Nguyễn', last_name: 'Văn Ánh' }));
  assert.ok(problems.some((p) => p.includes('splits into')));
  assert.ok(!problems.some((p) => p.includes('does not equal display')));
});

test('validateRow refuses a job_role that disagrees with the position', () => {
  assert.ok(validateRow(goodRow({ job_role: 'quality-inspector' })).some((p) => p.includes('job_role')));
});

test('validateRow refuses an org_unit that disagrees with the position', () => {
  assert.ok(validateRow(goodRow({ org_unit: 'Quality' })).some((p) => p.includes('org_unit')));
});

test('validateRow refuses an unknown position', () => {
  assert.ok(validateRow(goodRow({ position: 'Dancer' })).some((p) => p.includes('unknown position')));
});

test('validateRow refuses an unknown employment_type', () => {
  assert.ok(validateRow(goodRow({ employment_type: 'intern' })).some((p) => p.includes('employment_type')));
});

test('validateRow refuses an effective_from that is not YYYY-MM-DD', () => {
  for (const bad of ['', '01/12/2026', '2026-13-01', '2026-02-30']) {
    assert.ok(validateRow(goodRow({ effective_from: bad })).some((p) => p.includes('effective_from')), bad);
  }
});

test('validateRow refuses a malformed hired_on but allows it blank', () => {
  assert.ok(validateRow(goodRow({ hired_on: '2025/01/01' })).some((p) => p.includes('hired_on')));
});
