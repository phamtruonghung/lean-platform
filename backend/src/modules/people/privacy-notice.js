/*
 * The privacy notice's admin-editable facts and each Account's acknowledgement
 * of a version of it (migration 1805800000000).
 *
 * Nothing here supplies a legal fact: a value the administrator has not entered
 * is null (retention: an empty list) and the client shows a placeholder.
 *
 * `updateSettings` is partial: a key the body leaves out is left as it is, a
 * key given as null or an empty string clears it. The version can only stay or
 * go up; raising it is what makes every earlier acknowledgement stop counting.
 */

const { getPool, withActor } = require('../../platform/db');
const { httpError } = require('./errors');

const MAX_FIELD = 500;
const MAX_RETENTION_ITEMS = 50;
const MAX_RETENTION_TEXT = 500;
const MAX_VERSION = 1000000;

function toNotice(row) {
  return {
    version: row.notice_version,
    companyLegalName: row.company_legal_name,
    companyAddress: row.company_address,
    dataProtectionContact: {
      name: row.dpo_name,
      email: row.dpo_email,
      phone: row.dpo_phone
    },
    retention: row.retention
  };
}

async function getNotice() {
  const { rows: [row] } = await getPool().query('SELECT * FROM privacy_notice_settings WHERE id = 1');
  return toNotice(row);
}

function cleanText(value, label, max = MAX_FIELD) {
  if (value === null) return null;
  if (typeof value !== 'string') throw httpError(400, `${label} must be a string`);
  const trimmed = value.trim();
  if (trimmed === '') return null;
  if (trimmed.length > max) throw httpError(400, `${label} must be at most ${max} characters`);
  return trimmed;
}

function cleanRetention(value) {
  if (!Array.isArray(value)) throw httpError(400, 'retention must be an array');
  if (value.length > MAX_RETENTION_ITEMS) {
    throw httpError(400, `retention must have at most ${MAX_RETENTION_ITEMS} entries`);
  }
  return value.map((item, index) => {
    if (item === null || typeof item !== 'object' || Array.isArray(item)) {
      throw httpError(400, `retention[${index}] must be an object with category and period`);
    }
    const category = cleanText(item.category, `retention[${index}].category`, MAX_RETENTION_TEXT);
    const period = cleanText(item.period, `retention[${index}].period`, MAX_RETENTION_TEXT);
    if (category === null || period === null) {
      throw httpError(400, `retention[${index}] needs a non-empty category and period`);
    }
    return { category, period };
  });
}

async function updateSettings(body, accountId) {
  const input = body !== null && typeof body === 'object' && !Array.isArray(body) ? body : {};
  const sets = [];
  const params = [];
  const set = (column, value) => {
    params.push(value);
    sets.push(`${column} = $${params.length}`);
  };

  if ('companyLegalName' in input) set('company_legal_name', cleanText(input.companyLegalName, 'companyLegalName'));
  if ('companyAddress' in input) set('company_address', cleanText(input.companyAddress, 'companyAddress'));

  if ('dataProtectionContact' in input) {
    const contact = input.dataProtectionContact;
    if (contact === null || typeof contact !== 'object' || Array.isArray(contact)) {
      throw httpError(400, 'dataProtectionContact must be an object');
    }
    if ('name' in contact) set('dpo_name', cleanText(contact.name, 'dataProtectionContact.name'));
    if ('email' in contact) set('dpo_email', cleanText(contact.email, 'dataProtectionContact.email'));
    if ('phone' in contact) set('dpo_phone', cleanText(contact.phone, 'dataProtectionContact.phone'));
  }

  if ('retention' in input) {
    set('retention', JSON.stringify(cleanRetention(input.retention)));
  }

  let version;
  if ('version' in input) {
    version = input.version;
    if (!Number.isInteger(version) || version < 1 || version > MAX_VERSION) {
      throw httpError(400, 'version must be a positive integer');
    }
  }

  return withActor(accountId, async (client) => {
    const { rows: [current] } = await client.query(
      'SELECT notice_version FROM privacy_notice_settings WHERE id = 1 FOR UPDATE'
    );
    if (version !== undefined) {
      if (version < current.notice_version) {
        throw httpError(400, `version cannot go below the current version ${current.notice_version}`);
      }
      set('notice_version', version);
    }
    params.push(accountId);
    sets.push(`updated_by = $${params.length}`, 'updated_at = now()');
    const { rows: [row] } = await client.query(
      `UPDATE privacy_notice_settings SET ${sets.join(', ')} WHERE id = 1 RETURNING *`,
      params
    );
    return toNotice(row);
  });
}

async function getAcknowledgement(accountId) {
  const { rows: [row] } = await getPool().query(
    `SELECT s.notice_version AS current_version, a.acknowledged_at
       FROM privacy_notice_settings s
       LEFT JOIN privacy_notice_acknowledgements a
         ON a.app_user_id = $1 AND a.notice_version = s.notice_version
      WHERE s.id = 1`,
    [accountId]
  );
  return {
    currentVersion: row.current_version,
    acknowledged: row.acknowledged_at !== null,
    acknowledgedAt: row.acknowledged_at
  };
}

async function acknowledge(accountId, version) {
  if (!Number.isInteger(version) || version < 1) {
    throw httpError(400, 'version must be a positive integer');
  }
  const { rows: [current] } = await getPool().query(
    'SELECT notice_version FROM privacy_notice_settings WHERE id = 1'
  );
  if (version !== current.notice_version) {
    throw httpError(409, `The current privacy notice is version ${current.notice_version}`, 'NOTICE_VERSION_MISMATCH');
  }
  await withActor(accountId, (client) =>
    client.query(
      `INSERT INTO privacy_notice_acknowledgements (app_user_id, notice_version)
       VALUES ($1, $2)
       ON CONFLICT (app_user_id, notice_version) DO NOTHING`,
      [accountId, version]
    )
  );
  return getAcknowledgement(accountId);
}

module.exports = { getNotice, updateSettings, getAcknowledgement, acknowledge };
