/*
 * Role and Org Unit scope enforcement (issue #8, CONTEXT.md's Account,
 * Approval and Org Unit definitions).
 *
 * Five questions this file answers, and nowhere else in the People Module
 * does:
 *
 *   - "Is this Account an administrator?" — role alone, no grant row in
 *     play at all: an administrator holds no rows in `app_user_org_units`
 *     and needs none, since an administrator can act across every Site
 *     (issue #8's own acceptance criterion) by virtue of the role.
 *   - "Does this Account hold {read,write} scope over this Org Unit?" — a
 *     grant on the unit itself, or on any of its ancestors. `org_units.path`
 *     is an LTREE (see plant.js's own header on why); `target.path <@
 *     granted.path` is true exactly when `target` is `granted`'s own row or
 *     any descendant of it, which is what "a grant on a Site's root Org
 *     Unit reaches every unit beneath it" means as a single indexed (GiST)
 *     lookup rather than a recursive walk up or down the tree. Issue #204
 *     adds a third question to the same lookup — "does a grant carrying
 *     Quality authority reach this Org Unit?" (`quality: true`, ADR-0035) —
 *     which is the same containment test restricted to
 *     `app_user_org_units.quality_authority`, deliberately separate from
 *     `write` because neither implies the other. Issue #225 adds a fourth,
 *     `safety: true` (ADR-0035 applied a second time) — restricted instead to
 *     `app_user_org_units.safety_authority`, independent of both `write` and
 *     `quality` the same way those two are independent of each other.
 *   - "Where does this Account's own scope begin in a given Site's tree?" —
 *     a structurally different question from the two above: not "may the
 *     caller act on this one Org Unit" but "which Org Units, in this Site,
 *     are the caller's own entry points into it" (CONTEXT.md's Entry point,
 *     issue #24, ADR-0008) — grantedEntryPointIds below, which
 *     plant-routes.js calls only for a non-administrator browsing a Site's
 *     tree from its root.
 *   - "Which Org Units in this Site does a Grant carrying Safety authority
 *     reach?" — issue #224, ADR-0037: the same containment test canAct makes,
 *     asked of a whole Site at once and **without** the administrator
 *     short-circuit, because that ADR restricts a *read* by the Grant rather
 *     than by the role. safetyAuthorityOrgUnitIds below.
 *   - "Where may this Account work, across the whole Platform?" — issue #43,
 *     the caller's own answer to itself rather than a question about one
 *     Org Unit or one Site: orgUnitScopeFor below, with two callers now — GET
 *     /people/me (routes.js), to tell a caller its own reach, and issue #35's
 *     GET /sites/:siteId/org-units/search (plant-routes.js), which reuses the
 *     same raw Grant rows as its scope filter rather than a second, narrower
 *     query of its own. Deliberately not entry points: an administrator
 *     holds no grant rows (the first bullet above), so entry points for one
 *     would come back empty — exactly the "empty reads as nowhere" reading
 *     this function exists to rule out with an explicit `everywhere` flag
 *     instead. Each Grant also names the Org Units it reaches, itself plus its
 *     descendants (issue #110, ADR-0027), so a client can answer "is this
 *     Work order's Org Unit within my reach" without walking the tree itself.
 *
 * Nothing here is cached, memoised, or stashed on the token: `canAct` and
 * `canSeeSite` query `app_user_org_units` fresh on every call, the same
 * freshness `authenticate` (middleware.js) already gives an Account's own
 * role and `is_active` by re-resolving them from `app_users` per request
 * rather than trusting whatever the caller's token still claims. A grant
 * revoked or added by an administrator therefore takes effect on the
 * caller's very next request (issue #8's own freshness criterion), not
 * when a token happens to expire.
 *
 * Mostly a Module internal (ADR-0006), with two exceptions: `canAct` alone
 * was re-exported through index.js as of issue #59, since Maintenance becomes
 * a second Module with routes of its own to guard (#56, #57, #61, #62, #63)
 * and needs the exact same read/write grant check on the Org Unit an Asset
 * sits at that this Module's own writes already use, and `canSeeSite` joined
 * it as of issue #198, since raising a Concern is a question about a whole
 * Site rather than about one Org Unit and modules/actions has to ask the
 * weaker of the two — see index.js's own header for the full nine-export
 * list and the reasoning behind each entry, including why `canAct` crosses
 * this boundary as a plain function rather than a ready-made middleware. The
 * other seven names here — isAdmin, grantedEntryPointIds, orgUnitScopeFor,
 * requireAdmin, requireOrgUnitScope, requireSiteScope, requireSitePermission,
 * ROLES — stay internal: none of them has a caller outside People today
 * (again, see index.js's header for why, one bullet each). `npm run lint`'s
 * boundary check is the arbiter of what actually crosses, not this comment.
 */

const { getPool } = require('../../platform/db');
const { parseId, handleError, OUTSIDE_GRANTED_ORG_UNITS } = require('./errors');
const plant = require('./plant');
const roles = require('./roles');

// Mirrors the CHECK constraint on app_users.role in the baseline
// (`operator`, `supervisor`, `engineer`, `manager`, `admin`). Kept here,
// next to the one place role is treated as an authorization fact, and
// imported by service.js to validate an Approval's requested role — the
// same reasoning as plant.js's own UNIT_TYPES: a bad value should come back
// as a 400 with a clear message, not a raw constraint-violation error.
const ROLES = ['operator', 'supervisor', 'engineer', 'manager', 'admin'];

// The one place "is this Account an administrator?" is spelled out as a role
// comparison — canAct, canSeeSite and requireAdmin below, and the two route
// handlers (plant-routes.js) that need to know whether to skip their own
// per-row filter, all call this rather than writing `role === 'admin'` a
// fifth and sixth time.
function isAdmin(account) {
  return account.role === 'admin';
}

// `true` for role `admin` unconditionally, with no query at all — see the
// file header. Otherwise, a single indexed query: does the caller hold a
// grant, anywhere in `app_user_org_units`, whose Org Unit is `orgUnitId`
// itself or an ancestor of it? `write: true` restricts that to
// `can_write = TRUE` grants only; a read is satisfied by any grant at all,
// since read and write are grantable separately (issue #8's own criterion)
// and a write grant implies read rather than needing its own separate row.
//
// `quality: true` (issue #204, ADR-0035) is the same grant-reaching-downward
// test, restricted instead to grants carrying Quality authority
// (`quality_authority = TRUE`, migration 1799800000000) — the flag a later
// slice requires to grant a Concession, reopen a Non-conformance, open a CAPA
// and verify one held. It is deliberately a separate option from `write` and
// not folded into it: Quality authority does not imply write and write does
// not imply Quality authority, so a view-only grant may carry it and an edit
// grant need not (ADR-0035's own worked examples).
//
// `safety: true` (issue #225, ADR-0035 applied a second time) is the same
// test again, restricted to grants carrying Safety authority
// (`safety_authority = TRUE`, migration 1800700000000) — the flag the Safety
// Module (#223) requires to classify an injury, set or correct an incident's
// severity, record the days it cost and close it. Independent of both
// `write` and `quality` for the same reason those two are independent of
// each other: a Grant may carry any combination of the three.
//
// All three options are additive when asked for together — each contributes
// its own `AND` clause to the same query — though no caller in this Module
// asks for more than one at once today.
async function canAct({ account, orgUnitId, write = false, quality = false, safety = false }) {
  if (isAdmin(account)) return true;
  if (orgUnitId === null || orgUnitId === undefined) return false;

  const { rows } = await getPool().query(
    `SELECT 1
       FROM org_units target
       JOIN app_user_org_units auo ON auo.app_user_id = $1
       JOIN org_units granted ON granted.id = auo.org_unit_id
      WHERE target.id = $2
        AND target.path <@ granted.path
        ${write ? 'AND auo.can_write = TRUE' : ''}
        ${quality ? 'AND auo.quality_authority = TRUE' : ''}
        ${safety ? 'AND auo.safety_authority = TRUE' : ''}
      LIMIT 1`,
    [account.id, orgUnitId]
  );
  return rows.length > 0;
}

// Issue #646, ADR-0071: may the caller declare a person's OWN output at this
// Org Unit (a Section)? True for an administrator (no query, as canAct), false
// for no Org Unit, else true when the caller holds a Grant at the Org Unit
// itself, at an ancestor of it, **or at any Org Unit inside it**.
//
// The comparison is inverted on purpose, which is why this is not an option on
// canAct. canAct asks "is the place I act at inside a place I am granted"
// (`target.path <@ granted.path`), and that is right for a decision made about
// a place. A person's own output is different: an operator's Grant is the Area
// he works in (150 of 150 on production), and the output he declares is
// credited to the Section above it. A person declares where he works, so a
// Grant inside the Section is enough (`granted.path <@ target.path`), and
// the ancestor direction stays so a supervisor's Section Grant keeps working.
// It is for an Account whose credit is its own Employee: the caller must only
// ask it for an Account linked to one (output-routes.js does), since an
// unlinked Account can name anyone and stays under canAct.
// Like canAct there is no Site test: Org Unit paths are one tree and an id is
// global.
//
// By default it does NOT look at `can_write`: that flag is the Platform-wide
// write authority and the operator's Grants are all read-only. The function that
// gates the act is the role's permission (PRD_OUTPUT_CHANGE), asked by the
// route. canAct is unchanged and still answers every question about a place
// (a colleague's cartons, the Section summary).
//
// `write: true` (owner rule, 2026-12-04: a Supervisor or an area-level person
// may cancel a carton whenever they hold a WRITE Grant in that area) restricts
// the same comparison to `can_write = TRUE` Grants, mirroring canAct's `write`
// option. Default false, so every existing caller is unchanged.
async function canActWithinOrgUnit({ account, orgUnitId, write = false }) {
  if (isAdmin(account)) return true;
  if (orgUnitId === null || orgUnitId === undefined) return false;

  const { rows } = await getPool().query(
    `SELECT 1
       FROM org_units target
       JOIN app_user_org_units auo ON auo.app_user_id = $1
       JOIN org_units granted ON granted.id = auo.org_unit_id
      WHERE target.id = $2
        AND (target.path <@ granted.path OR granted.path <@ target.path)
        ${write ? 'AND auo.can_write = TRUE' : ''}
      LIMIT 1`,
    [account.id, orgUnitId]
  );
  return rows.length > 0;
}

// Whether the caller can see this Site at all — used to filter GET /sites
// (plant-routes.js) to what an administrator sees everything of and
// everyone else sees only in part, and (as of issue #198) by
// modules/actions' raise route to decide whether an Account may raise a
// Concern somewhere in this Site. Distinct from canAct, which answers
// about one particular Org Unit: a Site is visible if the caller holds any
// grant, read or write, on any Org Unit within it, at any depth — not only
// its root, since a grant deeper in the tree still means "I work somewhere
// in this Site" even though it does not reach the whole thing.
async function canSeeSite({ account, siteId }) {
  if (isAdmin(account)) return true;

  const { rows } = await getPool().query(
    `SELECT 1
       FROM app_user_org_units auo
       JOIN org_units ou ON ou.id = auo.org_unit_id
      WHERE auo.app_user_id = $1
        AND ou.site_id = $2
      LIMIT 1`,
    [account.id, siteId]
  );
  return rows.length > 0;
}

// Issue #224, ADR-0037: every Org Unit in one Site that a Grant carrying
// **Safety authority** reaches — the granted unit itself and every descendant,
// the same downward containment canAct tests one Org Unit at a time.
//
// **Deliberately no isAdmin short-circuit**, unlike canAct/canSeeSite and
// exactly like grantedEntryPointIds above. This answers a question about
// Grants, not about what an Account may do: ADR-0037 restricts reading an
// injured person's diagnosis to "a holder of Safety authority reaching the
// incident's Org Unit", and issue #224 states in so many words that an
// administrator who holds no such Grant is one of the callers the three fields
// are absent for — "since an administrator need not be in the chain". An
// administrator short-circuit here would hand every administrator every
// diagnosis in the plant, which is the one outcome that criterion rules out.
// This is **not** a second opinion about canAct({ safety: true }): that stays
// the predicate for the *writes* Safety authority gates (classifying,
// correcting a severity, recording days, closing), where ADR-0039's "an
// administrator holds it everywhere" applies unchanged.
//
// A whole Site at once rather than one Org Unit per call, because every caller
// has a Site in hand and one of them is a register of up to 200 rows spanning
// many Org Units — a per-row question there would be a query per row. Returns
// a plain array of Org Unit ids as **text**, matching orgUnitScopeFor's own
// `descendant.id::text`: ids are BIGINT, node-postgres hands those back as
// strings, and a caller's membership test compares like with like. DISTINCT
// because overlapping Grants — a line and a cell beneath it, both granted —
// would otherwise reach the same unit twice.
//
// ADR-0074: the Grant alone is not enough. Injury data is health data, so the
// reach is empty for an Account that does not hold `SAF_CLASSIFY` — the code
// that names "record or read an injured person's diagnosis" and that an
// administrator can take off a role. An administrator holds every code, so the
// check does not change what ADR-0037 says about administrators.
async function safetyAuthorityOrgUnitIds({ account, siteId }) {
  const held = await roles.effectivePermissions(account);
  if (!held.some((row) => row.code === 'SAF_CLASSIFY')) return [];

  const { rows } = await getPool().query(
    `SELECT DISTINCT reached.id::text AS id
       FROM app_user_org_units auo
       JOIN org_units granted ON granted.id = auo.org_unit_id
       JOIN org_units reached ON reached.path <@ granted.path
      WHERE auo.app_user_id = $1
        AND auo.safety_authority = TRUE
        AND reached.site_id = $2`,
    [account.id, siteId]
  );
  return rows.map((row) => row.id);
}

// Every Org Unit the caller's WRITE Grants reach, resolved in one query, for a
// caller that would otherwise ask canAct once per row (the PM sweep). Returns
// null for an administrator ("everywhere", as canAct's own short-circuit), else
// a Set of Org Unit ids as text — the same text ids orgUnitScopeFor hands back.
// A read-only Grant contributes nothing, matching canAct's `write: true`.
async function writeReachOrgUnitIds({ account }) {
  if (isAdmin(account)) return null;
  const { rows } = await getPool().query(
    `SELECT DISTINCT reached.id::text AS id
       FROM app_user_org_units auo
       JOIN org_units granted ON granted.id = auo.org_unit_id
       JOIN org_units reached ON reached.path <@ granted.path
      WHERE auo.app_user_id = $1
        AND auo.can_write = TRUE`,
    [account.id]
  );
  return new Set(rows.map((row) => row.id));
}

// Every Org Unit the caller's Grants reach, read or write alike: the same query
// as writeReachOrgUnitIds without the write filter. For a read that asks about a
// person (Production's per-person output, ADR-0072): "is this person's work Org
// Unit inside one of my granted Org Units". null for an administrator
// ("everywhere"), else a Set of Org Unit ids as text.
async function readReachOrgUnitIds({ account }) {
  if (isAdmin(account)) return null;
  const { rows } = await getPool().query(
    `SELECT DISTINCT reached.id::text AS id
       FROM app_user_org_units auo
       JOIN org_units granted ON granted.id = auo.org_unit_id
       JOIN org_units reached ON reached.path <@ granted.path
      WHERE auo.app_user_id = $1`,
    [account.id]
  );
  return new Set(rows.map((row) => row.id));
}

// The Org Units the caller is granted (any `can_write`) that sit at or inside
// the given Org Unit, as [{ id, code, name }] with the id as text. Names what a
// restricted reader of a Section does see (ADR-0072). Empty for a caller with
// no Grant in there.
async function grantedOrgUnitsWithin({ account, orgUnitId }) {
  const { rows } = await getPool().query(
    `SELECT DISTINCT granted.id::text AS id, granted.code, granted.name, granted.path
       FROM app_user_org_units auo
       JOIN org_units granted ON granted.id = auo.org_unit_id
       JOIN org_units scope ON scope.id = $2
      WHERE auo.app_user_id = $1
        AND granted.path <@ scope.path
      ORDER BY granted.path, granted.id::text`,
    [account.id, orgUnitId]
  );
  return rows.map((row) => ({ id: row.id, code: row.code, name: row.name }));
}

// Issue #24: a grant reaches downward only (canAct's `target.path <@
// granted.path`), so an Account granted a single deep Org Unit is invisible
// at the Site's root level — none of the Site's roots are at or beneath
// their grant, so browsing from the top is a dead end even though their own
// branch is real and GET /org-units/:id already honours it once they know
// its id. This answers a different question than canAct: not "can the
// caller act on this one Org Unit" but "where does the caller's own scope
// begin in this Site's tree" — every Org Unit in the Site the caller holds
// any grant on, read or write alike (an entry point is about reaching the
// tree at all, not about what the caller may do once there), that has no
// *other* granted Org Unit of theirs as a proper ancestor.
//
// The NOT EXISTS clause is the overlapping-grants answer issue #24 asks for:
// when the caller holds both a unit and a grant on one of its own
// descendants, the descendant is already reachable by walking down from the
// ancestor, so it is not its own entry point — only the topmost of a chain
// of grants comes back, and each entry point therefore comes back exactly
// once. `ou.path <@ ancestor.path` is the same downward-reachability test
// canAct uses, just asked in the other direction: "is some other granted Org
// Unit an ancestor of this one" rather than "is this Org Unit reachable from
// a grant".
//
// Deliberately no isAdmin short-circuit here, unlike canAct/canSeeSite:
// whether an administrator ever asks this question at all is the caller's
// call to make, not this module's — plant-routes.js's root-level Org Units
// listing already branches on isAdmin before reaching for this at all, so
// this function only ever answers honestly for the Account it is given.
// Returns a plain array of Org Unit ids, no formatted domain rows and no
// ordering: plant.js's listOrgUnitsByIds owns both the row shape and the
// sort_order, name ordering the rest of this Module's list endpoints use —
// this file's own boundary (see the file header) stops here.
async function grantedEntryPointIds({ account, siteId }) {
  const { rows } = await getPool().query(
    `SELECT ou.id
       FROM org_units ou
       JOIN app_user_org_units auo
         ON auo.org_unit_id = ou.id AND auo.app_user_id = $1
      WHERE ou.site_id = $2
        AND NOT EXISTS (
              SELECT 1
                FROM app_user_org_units ancestor_grant
                JOIN org_units ancestor ON ancestor.id = ancestor_grant.org_unit_id
               WHERE ancestor_grant.app_user_id = $1
                 AND ancestor.id <> ou.id
                 -- Belt-and-braces, not load-bearing: ou.site_id = $2 already
                 -- pins the outer row to one Site, and path <@ is only ever
                 -- true within a Site today (an Org Unit's path is a chain
                 -- of its own ancestors' ids, so no cross-Site path can be a
                 -- prefix of another's). Stated explicitly anyway so the two
                 -- halves of this query cannot disagree if an Org Unit were
                 -- ever reparented across Sites in the future.
                 AND ancestor.site_id = ou.site_id
                 AND ou.path <@ ancestor.path
            )`,
    [account.id, siteId]
  );
  return rows.map((row) => row.id);
}

// Issue #43: the caller's own Org Unit scope, across the whole Platform —
// not "may the caller act on this one Org Unit" (canAct) and not "which Org
// Units are the caller's entry points into this one Site"
// (grantedEntryPointIds), but "where does this Account work at all",
// answered once for GET /people/me (routes.js) rather than per-Site. Issue
// #35's Org Unit search reuses the exact same answer as its scope filter —
// see this file's own header for both callers.
//
// Short-circuits on the role, the same way canAct and canSeeSite do and
// unlike grantedEntryPointIds: an administrator holds no grant rows and
// needs none (see the file header), so an empty grant list would read as
// "nowhere" for the one Account that reaches everywhere. The bootstrap
// administrator (service.js) does hold rows, incidentally, for whichever
// Sites existed at its first sign-in — those are a leftover, not the
// source of its reach, so they are deliberately not returned either. The
// invariant a caller may rely on: everywhere === true implies grants is
// always empty, and vice versa.
//
// Returns the caller's Grant rows — both a line and a cell beneath it can
// both appear if both are individually granted — deliberately not collapsed
// to entry points; that stays grantedEntryPointIds's own job, answered
// per-Site on demand by GET /sites/:siteId/org-units (ADR-0008).
//
// Each Grant also carries `orgUnitIds`: every Org Unit that Grant reaches,
// the granted unit itself plus its descendants (issue #110, ADR-0027). A
// Grant reaches downward (`canAct`'s `target.path <@ granted.path`), so a
// caller holding only the granted ids cannot tell whether a Work order
// sitting on a descendant Org Unit is within its scope; resolving that tree
// here keeps the subtree walk on the server, where `path <@` and its GiST
// index already live, and leaves the client an exact-id membership test
// rather than an `ltree` it would have to parse. The granted unit is included
// in the list, so `reaches` and `canWriteAt` need one lookup and no special
// case for the row's own id.
//
// Each Grant also carries `qualityAuthority` (issue #204, ADR-0035), the flag
// migration 1799800000000 adds and Approval sets alongside the level. It is
// here for the same reason `canWrite` is and by the same ADR-0027 mechanism:
// whether a person may accept bad product on a line is a per-record question
// ("may I grant a Concession on *this* Non-conformance's Org Unit"), a Grant
// reaches downward, and the client must be able to answer it from the same
// scope it already reads for `canWriteAt` rather than by asking the server
// once per row. Reporting it beside each Grant's own reach is also what makes
// "the flag reaches downward like the Grant" a fact a caller can check over
// HTTP (`/me` is the only read that names a Grant's whole subtree), which is
// the reach `canAct({ quality: true })` answers with on the server.
//
// Each Grant also carries `safetyAuthority` (issue #225, ADR-0035 applied a
// second time), migration 1800700000000's flag, reported for the same reason
// and by the same mechanism as `qualityAuthority` above.
async function orgUnitScopeFor({ account }) {
  if (isAdmin(account)) return { everywhere: true, grants: [] };

  const { rows } = await getPool().query(
    `SELECT auo.org_unit_id, ou.site_id, auo.can_write, auo.quality_authority,
            auo.safety_authority,
            ARRAY(
              SELECT descendant.id::text
                FROM org_units descendant
               WHERE descendant.path <@ ou.path
               ORDER BY descendant.id
            ) AS org_unit_ids
       FROM app_user_org_units auo
       JOIN org_units ou ON ou.id = auo.org_unit_id
      WHERE auo.app_user_id = $1
      ORDER BY ou.site_id, auo.org_unit_id`,
    [account.id]
  );

  return {
    everywhere: false,
    grants: rows.map((row) => ({
      orgUnitId: row.org_unit_id,
      siteId: row.site_id,
      canWrite: row.can_write,
      qualityAuthority: row.quality_authority,
      safetyAuthority: row.safety_authority,
      orgUnitIds: row.org_unit_ids
    }))
  };
}

// "Must be an administrator" — the Approval queue, approving/rejecting an
// Account, deactivating one, and creating a Site or a root Org Unit are all
// gated on the role alone; no Org Unit is in play yet, so this needs no
// database query of its own. Must run after authenticate() (req.account).
function requireAdmin(req, res, next) {
  if (!isAdmin(req.account)) {
    return res.status(403).json({ message: 'This action requires the administrator role.' });
  }
  return next();
}

// requireAdmin plus a stable machine-readable `code` beside the unchanged
// sentence, so a client can match the refusal without matching its wording
// (issue #252: every cost catalogue write refusal carries one).
//
// Deleted by the ADR-0061 retrofit (issue #509): its only two callers — the two
// cost-catalogue route files — now ask `PPL_COST_RATES_MAINTAIN` /
// `PPL_PRODUCT_COSTS_MAINTAIN`, whose refusal already carries
// `PERMISSION_REQUIRED` and the code, so this wrapper has no importer left.

// "May this Account use this function at all?" — the role half of the model,
// asked with a permission code from `permissions.js` (issue #492, ADR-0061).
//
// The code is looked up on every guarded request rather than trusted from the
// token, for the same freshness reason this file's header gives for `canAct`:
// an administrator editing a role takes effect on the caller's next request.
//
// The refusal names the code, not the role: an Account can hold the function
// through any of its roles, and telling a caller "you need supervisor" when a
// role they do not have would also do it is a sentence that sends them to the
// wrong person. The `code` field is the stable half — match on
// `PERMISSION_REQUIRED` and read `permission` for which one.
function requirePermission(permission) {
  const required = String(permission).trim().toUpperCase();

  return async function requirePermissionMiddleware(req, res, next) {
    try {
      const held = await roles.effectivePermissions(req.account);
      if (!held.some((row) => row.code === required)) {
        return res.status(403).json({
          message: `This action requires the ${required} permission.`,
          code: 'PERMISSION_REQUIRED',
          permission: required
        });
      }
      return next();
    } catch (error) {
      return handleError(error, res, next);
    }
  };
}

// The caller's own effective permissions and roles, in the shape `/me`
// answers with and `requirePermission` decides with. Kept here beside
// `orgUnitScopeFor` for the same reason: both answer "what is true of the
// caller right now", not "what is true of this one row".
async function permissionsForAccount(account) {
  const [permissions, roleCodes] = await Promise.all([
    roles.effectivePermissions(account),
    roles.roleCodesForAccount(account)
  ]);
  return { permissions: permissions.map((row) => row.code), roles: roleCodes };
}

// "Must hold {read,write} scope on the Org Unit this route names" —
// issue #8's own 403-vs-404 rule, settled in this order and no other:
// existence first (plant.getOrgUnit's own 404 if the route's id names
// nothing at all), scope second (this middleware's 403 if it names a real
// Org Unit the caller has no grant reaching). Reversing that order would
// let a caller tell an id exists from a 403 where a stranger gets a 404 for
// one that does not — exactly the leak the criterion rules out, so
// existence is always resolved before scope is ever asked about.
//
// `paramName` defaults to the route's own `:id` — every route this guards
// today names its Org Unit that way; the parameter exists so a future route
// with a differently-named param is not forced to rename it to fit here.
function requireOrgUnitScope({ write = false, paramName = 'id' } = {}) {
  return async (req, res, next) => {
    try {
      const orgUnitId = parseId(req.params[paramName]);
      const orgUnit = await plant.getOrgUnit(orgUnitId); // throws the 404.
      const allowed = await canAct({ account: req.account, orgUnitId: orgUnit.id, write });
      if (!allowed) {
        return res.status(403).json({ message: OUTSIDE_GRANTED_ORG_UNITS });
      }
      // The route handler would otherwise re-fetch the exact row this
      // middleware just resolved — stashed here so it does not have to.
      req.orgUnit = orgUnit;
      return next();
    } catch (error) {
      return handleError(error, res, next);
    }
  };
}

// "Must be able to see the Site this route names" — the single-Site
// counterpart to requireOrgUnitScope above, for GET /sites/:siteId
// (plant-routes.js). The list endpoints (GET /sites, GET
// /sites/:siteId/org-units) have nothing to 403 on — a list is filtered
// down to what the caller can see instead — but a single fetch by id is
// exactly the shape where "filter it out of a list" does not apply: either
// the caller can see this one Site or they cannot, so a direct refusal is
// the right shape, following the same existence-before-scope ordering (and
// the same 403 body) as requireOrgUnitScope: plant.getSite's own 404 first
// if the id names no Site at all, then canSeeSite's 403 if it names a real
// Site the caller holds no grant within.
function requireSiteScope({ paramName = 'siteId' } = {}) {
  return async (req, res, next) => {
    try {
      const siteId = parseId(req.params[paramName]);
      const site = await plant.getSite(siteId); // throws the 404.
      const allowed = await canSeeSite({ account: req.account, siteId: site.id });
      if (!allowed) {
        return res.status(403).json({ message: OUTSIDE_GRANTED_ORG_UNITS });
      }
      // The route handler would otherwise re-fetch the exact row this
      // middleware just resolved — stashed here so it does not have to.
      req.site = site;
      return next();
    } catch (error) {
      return handleError(error, res, next);
    }
  };
}

// "Must hold {permission}, and the named Site must exist" — the Site
// correction route (issue #137). It is a separate middleware from
// `requirePermission` only to keep issue #8's existence-before-scope ordering:
// the id is resolved first, so an unknown or malformed id is a 404 (never a
// 403 that would let a caller tell "no such Site" from "not allowed"), and the
// code is asked only once the Site is known to exist. The resolved row is
// stashed on `req.site`, as `requireSiteScope` does.
//
// Phase 2d of the ADR-0061 retrofit replaced `requireSiteAdmin` with this: the
// role comparison is now the code the route carries (`PPL_ORG_UNITS_CHANGE`),
// and the ordering the role version established is kept verbatim. Seeded on
// ROLE_ADMIN alone, so the same callers pass; the refusal body is now
// `PERMISSION_REQUIRED` naming the code, and an administrator can take the
// door off a role, which is the point of the model.
function requireSitePermission(permission, { paramName = 'siteId' } = {}) {
  const required = requirePermission(permission);
  return async (req, res, next) => {
    try {
      const siteId = parseId(req.params[paramName]);
      const site = await plant.getSite(siteId); // throws the 404.
      // `required` answers 403 itself when the code is missing, so `next` is
      // only ever reached by a caller that holds it — the same synchronous
      // shape requireSiteScope uses to stash its row.
      await required(req, res, () => {
        req.site = site;
        next();
      });
    } catch (error) {
      return handleError(error, res, next);
    }
  };
}

module.exports = {
  ROLES,
  isAdmin,
  canAct,
  canActWithinOrgUnit,
  canSeeSite,
  safetyAuthorityOrgUnitIds,
  writeReachOrgUnitIds,
  readReachOrgUnitIds,
  grantedOrgUnitsWithin,
  grantedEntryPointIds,
  orgUnitScopeFor,
  permissionsForAccount,
  requirePermission,
  requireAdmin,
  requireOrgUnitScope,
  requireSiteScope,
  requireSitePermission
};
