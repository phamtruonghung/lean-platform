/*
 * The pure half of scripts/import-roster.js: parsing the roster CSV and
 * deciding whether a row may be written. No database, no I/O.
 */

const COLUMNS = [
  'employee_no', 'first_name', 'last_name', 'display', 'position', 'job_role',
  'org_unit', 'employment_type', 'hired_on', 'effective_from'
];

// Mirrors EMPLOYMENT_TYPES in src/modules/people/directory.js (and the CHECK
// on employees.employment_type); a test pins the two together.
const EMPLOYMENT_TYPES = ['permanent', 'temporary', 'agency', 'contractor', 'apprentice'];

const POSITION_TO_JOB_ROLE = {
  'Production Operator': 'operator',
  'Production Team Leader': 'production-team-leader',
  'Production Shift Supervisor': 'production-shift-supervisor',
  'Quality Inspector': 'quality-inspector',
  'Quality Team Leader': 'quality-team-leader',
  'Maintenance Operator': 'maintenance-operator',
  'Maintenance Team Leader': 'maintenance-team-leader',
  'Warehouse Operator': 'warehouse-operator',
  'Warehouse Team Leader': 'warehouse-team-leader',
  'Cleaning Operator': 'cleaning-operator',
  'Maintenance Warehouse Staff': 'maintenance-warehouse-staff'
};

const POSITION_TO_DEPARTMENT = {
  'Production Operator': 'Production',
  'Production Team Leader': 'Production',
  'Production Shift Supervisor': 'Production',
  'Quality Inspector': 'Quality',
  'Quality Team Leader': 'Quality',
  'Maintenance Operator': 'Maintenance',
  'Maintenance Team Leader': 'Maintenance',
  'Warehouse Operator': 'Warehouse',
  'Warehouse Team Leader': 'Warehouse',
  'Cleaning Operator': 'Cleaning',
  'Maintenance Warehouse Staff': 'Maintenance'
};

function positionKey(position) {
  return String(position ?? '').trim().replace(/\s+/g, ' ').toLowerCase();
}

function lookupByPosition(table, position) {
  const key = positionKey(position);
  const hit = Object.keys(table).find((name) => name.toLowerCase() === key);
  return hit === undefined ? undefined : table[hit];
}

const jobRoleForPosition = (position) => lookupByPosition(POSITION_TO_JOB_ROLE, position);
const departmentForPosition = (position) => lookupByPosition(POSITION_TO_DEPARTMENT, position);

// Rows as objects keyed by the header. Accepts a BOM, CRLF or LF, and skips
// blank lines. There are no quoted fields in the roster, so none are parsed.
function parseCsv(text) {
  const lines = String(text).replace(/^﻿/, '').split(/\r\n|\n|\r/).filter((l) => l.trim() !== '');
  if (lines.length === 0) return [];
  const header = lines[0].split(',').map((h) => h.trim());
  return lines.slice(1).map((line) => {
    const cells = line.split(',');
    const row = {};
    header.forEach((name, i) => { row[name] = (cells[i] ?? '').trim(); });
    return row;
  });
}

function missingColumns(text) {
  const first = String(text).replace(/^﻿/, '').split(/\r\n|\n|\r/)[0] ?? '';
  const header = first.split(',').map((h) => h.trim());
  return COLUMNS.filter((c) => !header.includes(c));
}

// first_name is every word but the last, last_name is the last word.
function splitName(display) {
  const words = String(display ?? '').trim().split(/\s+/).filter(Boolean);
  if (words.length === 0) return { firstName: '', lastName: '' };
  return { firstName: words.slice(0, -1).join(' '), lastName: words[words.length - 1] };
}

const nfc = (s) => String(s ?? '').normalize('NFC');

function isIsoDate(value) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const d = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === value;
}

// Returns a list of problems; an empty list means the row may be written.
function validateRow(row) {
  const problems = [];
  const { employee_no: employeeNo, first_name: first, last_name: last, display } = row;

  if (!employeeNo) problems.push('employee_no is empty');
  if (!first) problems.push('first_name is empty');
  if (!last) problems.push('last_name is empty');

  if (nfc(`${first} ${last}`) !== nfc(display)) {
    problems.push(`first_name + last_name does not equal display ("${first} ${last}" vs "${display}")`);
  }

  const split = splitName(display);
  if (nfc(split.firstName) !== nfc(first) || nfc(split.lastName) !== nfc(last)) {
    problems.push(`display splits into "${split.firstName}" / "${split.lastName}", not the given first_name / last_name`);
  }

  const expectedRole = jobRoleForPosition(row.position);
  const expectedDepartment = departmentForPosition(row.position);
  if (expectedRole === undefined) {
    problems.push(`unknown position "${row.position}"`);
  } else {
    if (row.job_role !== expectedRole) {
      problems.push(`job_role "${row.job_role}" disagrees with position "${row.position}" (expected ${expectedRole})`);
    }
    if (row.org_unit !== expectedDepartment) {
      problems.push(`org_unit "${row.org_unit}" disagrees with position "${row.position}" (expected ${expectedDepartment})`);
    }
  }

  if (!EMPLOYMENT_TYPES.includes(row.employment_type)) {
    problems.push(`employment_type "${row.employment_type}" is not one of: ${EMPLOYMENT_TYPES.join(', ')}`);
  }
  if (!isIsoDate(row.effective_from ?? '')) {
    problems.push(`effective_from "${row.effective_from}" is not YYYY-MM-DD`);
  }
  if (row.hired_on && !isIsoDate(row.hired_on)) {
    problems.push(`hired_on "${row.hired_on}" is not YYYY-MM-DD`);
  }

  return problems;
}

module.exports = {
  COLUMNS,
  EMPLOYMENT_TYPES,
  POSITION_TO_JOB_ROLE,
  POSITION_TO_DEPARTMENT,
  jobRoleForPosition,
  departmentForPosition,
  parseCsv,
  missingColumns,
  splitName,
  validateRow
};
