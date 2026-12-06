/*
 * Anonymising a former Employee (ADR-0075).
 *
 * The identifiers on the Employee and its Account are overwritten in place,
 * never deleted: every business row that names the Employee by id (attendance,
 * training, Safety, Work orders) stays and now names a pseudonym, ANON-<id>.
 * What is removed outright is what only ever let the person sign in: password,
 * sessions, floor PIN and technician identifications. Signature images are
 * emptied in place (a training row still points at the Signature row).
 *
 * Personal remarks scoped to the Employee are blanked, and the audit trail's
 * copies of the personal values are replaced — all in one transaction, so a
 * failure leaves nothing half done. What this does NOT reach is listed in
 * ADR-0075.
 */

const { getPool, withActor } = require('../../platform/db');
const { httpError, notFound } = require('./errors');

const MASK = '[anonymised]';

// Keys whose value is personal in a row copied into audit_log.
const PERSONAL_KEYS = [
  'first_name', 'last_name', 'display_name', 'work_email', 'employee_no',
  'email', 'external_subject', 'image', 'note', 'decision_note', 'pin_hash'
];

function maskedJson(column) {
  return `CASE WHEN ${column} IS NULL THEN NULL ELSE (
            SELECT jsonb_object_agg(t.k, CASE WHEN t.k = ANY($3::text[]) AND t.v <> 'null'::jsonb
                                              THEN to_jsonb($4::text) ELSE t.v END)
              FROM jsonb_each(${column}) AS t(k, v)) END`;
}

async function scrubAudit(client, tableName, ids) {
  if (ids.length === 0) return;
  await client.query(
    `UPDATE audit_log
        SET old_values = ${maskedJson('old_values')},
            new_values = ${maskedJson('new_values')}
      WHERE table_name = $1 AND record_id = ANY($2::bigint[])`,
    [tableName, ids, PERSONAL_KEYS, MASK]
  );
}

async function ids(client, sql, params) {
  const { rows } = await client.query(sql, params);
  return rows.map((row) => row.id);
}

function result(row) {
  return {
    employeeId: row.id,
    reference: `ANON-${row.id}`,
    anonymisedAt: row.anonymised_at.toISOString()
  };
}

async function anonymiseEmployee(id, actingAccountId) {
  return withActor(actingAccountId, async (client) => {
    const { rows: [employee] } = await client.query(
      'SELECT id, is_active, anonymised_at FROM employees WHERE id = $1 FOR UPDATE',
      [id]
    );
    if (!employee) throw notFound('Employee');
    if (employee.anonymised_at) return result(employee);

    const { rows: [account] } = await client.query(
      'SELECT id FROM app_users WHERE employee_id = $1 FOR UPDATE',
      [id]
    );
    // ADR-0013: an administrator never acts on their own Account.
    if (account && String(account.id) === String(actingAccountId)) {
      throw httpError(403, 'An administrator cannot anonymise their own Employee record — ask another administrator.');
    }
    if (employee.is_active) {
      throw httpError(409, 'Only a Departed Employee can be anonymised — record the departure first.');
    }

    const ref = `ANON-${id}`;

    // Sign-in material: not business records, so deleted.
    if (account) {
      await client.query('DELETE FROM account_sessions WHERE app_user_id = $1', [account.id]);
      await client.query('DELETE FROM account_credentials WHERE app_user_id = $1', [account.id]);
      await client.query(
        `UPDATE app_users
            SET email = $2, display_name = $3, external_subject = NULL, is_active = FALSE
          WHERE id = $1`,
        [account.id, `anon-${id}@anonymised.invalid`, ref]
      );
    }
    const floorCredentialIds = await ids(
      client, 'DELETE FROM employee_floor_credentials WHERE employee_id = $1 RETURNING id', [id]
    );
    await client.query('DELETE FROM technician_identifications WHERE employee_id = $1', [id]);

    // Signature images: emptied in place, the row stays for the training
    // records that name it.
    const signatureIds = await ids(
      client,
      `UPDATE employee_signatures
          SET image = ''::bytea, image_bytes = 0, kept = FALSE,
              superseded_at = COALESCE(superseded_at, now())
        WHERE employee_id = $1 RETURNING id`,
      [id]
    );

    // Personal remarks scoped to this Employee.
    const leaveIds = await ids(
      client,
      `UPDATE leave_requests SET note = NULL, decision_note = NULL
        WHERE employee_id = $1 RETURNING id`,
      [id]
    );
    const attendanceIds = await ids(
      client, 'UPDATE attendance_records SET note = NULL WHERE employee_id = $1 RETURNING id', [id]
    );
    const skillIds = await ids(
      client, 'UPDATE employee_skills SET note = NULL WHERE employee_id = $1 RETURNING id', [id]
    );

    const { rows: [updated] } = await client.query(
      `UPDATE employees
          SET employee_no = $2, first_name = $2, last_name = '', work_email = NULL,
              anonymised_at = now()
        WHERE id = $1
        RETURNING id, anonymised_at`,
      [id, ref]
    );

    // The audit trail copied whole rows, personal values included.
    if (account) await scrubAudit(client, 'app_users', [account.id]);
    await scrubAudit(client, 'employees', [id]);
    await scrubAudit(client, 'employee_floor_credentials', floorCredentialIds);
    await scrubAudit(client, 'employee_signatures', signatureIds);
    await scrubAudit(client, 'leave_requests', leaveIds);
    await scrubAudit(client, 'attendance_records', attendanceIds);
    await scrubAudit(client, 'employee_skills', skillIds);

    await client.query(
      `INSERT INTO audit_log (table_name, record_id, operation, changed_by, new_values)
       VALUES ('employees', $1, 'UPDATE', $2, $3::jsonb)`,
      [id, actingAccountId, JSON.stringify({ event: 'anonymised', ref })]
    );

    return result(updated);
  });
}

module.exports = { anonymiseEmployee };
