/*
 * The People Module's entry point (ADR-0006). Everything another Module or
 * `src/index.js` needs from People comes through here — never through
 * `./service`, `./plant`, `./middleware`, `./directory`, `./authorization`,
 * `./job-roles`, `./errors` or `./skills` directly.
 *
 * `router` combines its route files under the one `/api/people` mount:
 * routes.js (Accounts, issue #6), plant-routes.js (Sites and the Org Unit
 * tree, issue #7), directory-routes.js (the Employee directory, issue #9,
 * plus Org Unit assignments, issue #10), job-role-routes.js (the job role
 * catalogue, issue #10), skill-routes.js (the skills matrix — the skill
 * catalogue, an Employee holding a skill, and skill coverage, issue #11),
 * attendance-routes.js (the attendance sheet — one per shift instance,
 * pre-filled, recorded, confirmed and corrected, plus the absence reason
 * catalogue, issue #249), leave-requests-routes.js (an Employee's request for
 * time off and a supervisor's decision on it, issue #265), training-routes.js
 * (the Training record — raised as a draft, corrected while a draft, and read as
 * a register, issue #287), signature-routes.js (an Employee's own Signature,
 * issue #317), assessment-question-routes.js (the assessment Question bank,
 * issue #588 - five routes, the paste all-or-nothing), assessment-routes.js
 * (issue #588: the Assessment itself - create, correct, assign, close; the
 * candidate's own Attempt - start, answer, submit, cancel, retake, end the
 * floor sitting; and the Marker's queue, paper, mark and result, over
 * assessments.js, assessment-marking.js and the lazy time sweep in
 * assessment-sweep.js), and — issue #252 —
 * cost-rate-routes.js and product-cost-routes.js, the two catalogues that maintain the prices the
 * baseline's cost views already resolve through `resolve_cost_rate` and
 * `product_standard_cost`. Those two live in this Module rather than one of
 * their own because People already owns the Org Unit and cost-centre
 * vocabulary a rate is scoped by, and two CRUD surfaces do not earn a Module;
 * see cost-rates.js's own header.
 *
 * `floorRouter` (floor-routes.js, plus floor-training-routes.js, issue #293 - a
 * Trainee's answer at the device, and floor-assessment-routes.js, issue #588 -
 * an Employee sitting an Assessment at the device, credentialed per running
 * Attempt by assessment-sittings.js) is a second router rather than a sixth file
 * inside `router`, and that is issue #201's one deliberate oddity: floor-routes.js owns the
 * shared floor device's HTTP surface (ADR-0016), which this Module took over
 * from Maintenance, but its ADDRESS stayed under `/api/maintenance` because
 * that is what deployed devices are pointed at and the frontend is not part
 * of the move. `src/index.js` mounts it there — see that file's own comment
 * and floor-routes.js's header. Folding it into `router` instead would have
 * moved every floor device's URL to `/api/people/...`, which is exactly the
 * change this prefactor exists to avoid.
 *
 * All five belong to this Module per CONTEXT.md — see plant.js's own header
 * for why Sites/Org Units live here rather than in a Module of their own,
 * ADR-0009 for why the Employee directory is readable platform-wide rather
 * than Org-Unit-scoped the way Sites and Org Units are, and ADR-0010 for why
 * Org Unit assignments (kept in directory-routes.js, not a separate file —
 * see that file's own header) are scoped differently again from the rest of
 * the directory's write surface, and why ADR-0010's own Consequences section
 * pre-decides that an Employee holding a skill (skill-routes.js's PUT
 * /employees/:id/skills/:skillId) is administrator-only rather than
 * Org-Unit-scoped the same way.
 *
 * Issue #59 widens this beyond `router` and the two auth middlewares, since
 * Maintenance is about to become the second Module with routes of its own to
 * guard — see ADR-0006's own "What a Module's entry point may expose"
 * section for the rule this export list follows: questions, not commands
 * (no export here writes a People record on a caller's behalf); values, not
 * control flow (a lookup returns null for "no such row", never a throw
 * carrying an HTTP status into a caller that does not own People's error
 * funnel); domain, not utility (no `parseId`/`httpError`/`notFound`/
 * `handleError` from errors.js, and no `escapeLikePattern` from sql.js,
 * crosses this boundary — People is not a library).
 *
 * `authenticate`/`requireActive` are the documented exception to the first
 * two clauses, and the ADR says so rather than pretending otherwise: they are
 * control flow, and `authenticate` writes — an identity signing in for the
 * first time gets its Account row created here (issue #6), so a first-ever
 * sign-in landing on a Maintenance route writes People's `app_users` through
 * another Module's request path. That is allowed because there is one
 * identity provider and one Account per person Platform-wide (ADR-0002): a
 * second Module cannot answer "is this caller signed in and admitted"
 * without re-implementing Accounts, which is the data seam this whole ADR
 * refuses. The rule stays narrow — a Module may export middleware that
 * establishes the caller's identity, and only that.
 *
 * Exactly seventeen exports, each justified below against the sibling ticket
 * that needs it:
 *
 *   - router — mounted by src/index.js, which lives outside `modules/` and so
 *     is not a cross-Module caller the boundary checker even looks at; this
 *     is not really a clause-1/2/3 export at all, just the one every Module
 *     needs to be reachable over HTTP.
 *   - floorRouter — the same special case as `router`, for the surface this
 *     Module took over in #201: a router is mounted, never called, so none of
 *     the three clauses evaluate it. It is kept apart from `router` only so
 *     that src/index.js can mount it at the frozen `/api/maintenance`
 *     prefix; see the header above.
 *   - authRouter — issue #268, the same special case again: mounted at
 *     `/api/auth` by src/index.js, never called, because sign-in is the door
 *     every other route's bearer token comes through rather than a People
 *     resource under `/api/people`.
 *   - kpiRegistry — issue #251, parent #247: this Module's contribution to the
 *     tier board, `PPL_ABSENTEEISM` and `PPL_HEADCOUNT`, read from the
 *     attendance #249 records. Like `quality.kpiRegistry` and
 *     `safety.kpiRegistry` it is data rather than a route (issue #202's own
 *     composition): src/index.js spreads every Module's contribution into one
 *     registry and hands it to the board's route, so no Module has to know
 *     about another, and the board keeps its single address inside
 *     Maintenance. ADR-0006 allows it under all three clauses — read-only data
 *     about records this Module owns, a value rather than a command, and
 *     domain rather than utility. kpi-registry.js's own header argues each
 *     entry, each deliberate absence, and why neither entry needs board.js's
 *     `compute` escape hatch the way `SAF_TRIR`/`SAF_LTIFR` do.
 *   - authenticate, requireActive — every Maintenance route in #56, #57,
 *     #61, #62, #63 sits behind these two, the same as every People route
 *     does today; a second Module guarding its own routes needs the exact
 *     same "is there a session" / "is that Account approved and active"
 *     checks, not a reimplementation of them.
 *   - canAct — every write in that chain calls this with `{ write: true }`
 *     against the Org Unit the Asset in question sits at, the same
 *     read/write grant check plant-routes.js and directory-routes.js already
 *     gate their own writes with (issue #8). Re-exporting the function
 *     rather than a `requireOrgUnitScope`-shaped middleware is deliberate —
 *     no Maintenance route is path-param-keyed on an Org Unit id the way
 *     People's own `/org-units/:id` routes are (an Asset's Org Unit is read
 *     off the Asset row, not the URL), so there is no `:id` for a ready-made
 *     middleware to parse in the first place; `canAct` is the reusable part.
 *     Two sharp edges a caller outside People must know about, since People's
 *     own call sites have always known them by convention: `write` defaults
 *     to FALSE, so a write handler that forgets `{ write: true }` is
 *     authorised by any read grant and fails open with no error anywhere;
 *     and the `admin` short-circuit returns true before the null-Org-Unit
 *     guard, so `canAct({ account: anAdmin, orgUnitId: null, write: true })`
 *     is true — resolve the Org Unit with findOrgUnit and handle null BEFORE
 *     asking about scope, which is the existence-before-scope ordering
 *     issue #8 already settled inside People. Issue #204 adds a third option
 *     beside `write` — `quality: true`, ADR-0035 — which asks the same
 *     grant-reaching-downward question restricted to grants carrying Quality
 *     authority (the flag migration 1799800000000 puts on a Grant). It is
 *     for a different kind of decision, not a stricter write: the Quality
 *     Module's later slices ask it before releasing nonconforming product or
 *     opening an investigation (a Concession, reopening a Non-conformance,
 *     opening or verifying a CAPA), and it is deliberately independent of
 *     `write` in both directions because ADR-0035 rejects both "any write
 *     grant" and "Quality authority implies write". It carries the same two
 *     sharp edges as `write` — it defaults to FALSE, and an administrator
 *     answers true with no Org Unit at all — so a caller outside People
 *     resolves the Org Unit first, exactly as it already does for a write.
 *   - canActWithinOrgUnit — #646, ADR-0071: whether the caller holds a Grant at
 *     an Org Unit, above it, or anywhere inside it, with no regard to
 *     `can_write` unless `write: true` is passed (default false), which
 *     restricts it to write Grants — carton cancel, owner rule 2026-12-04: a
 *     write Grant in the area is enough to cancel. It is canAct's comparison inverted, for one purpose: a
 *     person's own output (an Account linked to an Employee) is declared where they work, and an operator's Grant
 *     is the Area inside the Section the output is recorded at. It crosses
 *     this boundary for the same reason canAct does — which Org Units a Grant
 *     reaches is People's own judgment about People's own rows — and it is a
 *     question returning a value. It is not a weaker canAct to reach for
 *     whenever canAct refuses: a decision about a place still asks canAct.
 *   - canSeeSite — #198: a Concern is a report rather than a decision, and
 *     CONTEXT.md's Concern entry says anyone on the floor may raise one where
 *     they found it "whether or not they hold a Grant reaching that Org Unit".
 *     `modules/actions` therefore has to be able to ask the weaker of People's
 *     two questions about a place — not `canAct` at one Org Unit, but "can
 *     this Account see this Site at all", which is exactly the predicate
 *     GET /sites already filters by (any Grant, read or write, on any Org Unit
 *     within the Site, at any depth — authorization.js's canSeeSite). It
 *     crosses this boundary for the same reason `canAct` above does: which
 *     Org Units a Grant reaches is People's own judgment about People's own
 *     rows, and a second Module re-spelling that query is the data seam
 *     ADR-0006 refuses. Every other kind of Action — and everything that
 *     changes one after it is raised — still goes through `canAct` at its own
 *     Org Unit, unchanged by #198.
 *   - writeReachOrgUnitIds — the Org Units (as a Set of text ids, or null for an
 *     administrator) the caller's WRITE Grants reach, resolved once so the PM
 *     sweep does not ask canAct per candidate. Same reason as canAct: which
 *     Org Units a Grant reaches is People's own judgment; it returns a value.
 *   - readReachOrgUnitIds — #657, ADR-0072: writeReachOrgUnitIds without the
 *     write filter: every Org Unit any of the caller's Grants reaches (null for
 *     an administrator), for a read that asks about a person's work Org Unit.
 *   - grantedOrgUnitsWithin — #657, ADR-0072: the caller's own granted Org Units
 *     at or inside one Org Unit, as [{ id, code, name }], so a restricted
 *     reader of a Section can be told what they do see.
 *   - safetyAuthorityOrgUnitIds — #224, ADR-0037: which Org Units in one Site
 *     a Grant carrying Safety authority reaches. It crosses this boundary for
 *     the same reason canAct and canSeeSite do — which Org Units a Grant
 *     reaches is People's own judgment about People's own rows — and it is a
 *     question returning a value, so it is clauses 1 and 2 exactly. It is here
 *     rather than folded into `canAct` because it answers a **different**
 *     question from either of canAct's existing options, in two ways that both
 *     matter. It is asked of a whole Site at once, because the Safety
 *     Module's register serialises up to 200 incidents spanning many Org Units
 *     and a per-row canAct would be a query per row; and it carries **no
 *     administrator short-circuit**, because ADR-0037 restricts reading an
 *     injured person's diagnosis to a holder of the Grant and issue #224
 *     names an administrator without one as a caller the fields are withheld
 *     from. canAct({ safety: true }) stays exactly what it is and is still
 *     what Safety's own *writes* ask — see authorization.js's own comment
 *     above the function for why the two are not in tension.
 *   - findOrgUnit — #56 only: the client picks `orgUnitId` in the request
 *     body when placing an Asset, so Maintenance must resolve it before it
 *     can even ask canAct about scope (existence before scope — the same
 *     ordering ADR-0008/issue #8 already settled inside People) and 404 a
 *     bad one itself, in its own wording. #57 needs no resolution at all —
 *     it reads the Org Unit id off the Asset row by trigger, already proven
 *     to exist.
 *   - findSite — #56: GET /sites/:siteId/assets names a Site in its own path
 *     and must 404 an unknown one in Maintenance's own wording, exactly the
 *     "existence before scope" shape findOrgUnit serves above, one level up
 *     the tree. plant.js splits getSite (throws) into findSite (null) and
 *     getSite (still throws, still People's internal 404) the same way it
 *     already split getOrgUnit/findOrgUnit — see that file's own header.
 *   - findEmployee — #62: validate the assignee named on a work order
 *     actually exists, and read `isActive` off the result so a departed
 *     Employee is never offered as an assignee, without reaching past this
 *     Module's boundary to query `employees` directly.
 *   - findDeviceByCredential, findValidIdentification, deviceReachesOrgUnit,
 *     findDeviceContext — #201: the shared floor device and the
 *     identification presented on it moved into this Module, and Maintenance
 *     keeps the two doors that consult them. `findDeviceByCredential` is
 *     asked by a floor write and by Maintenance's own floor read ("is this a
 *     device, and is it switched on", 401 when not);
 *     `findValidIdentification` by a floor write only ("who does this device
 *     say is standing at it" — null when the token is missing, expired or
 *     from another device); `deviceReachesOrgUnit` by a floor write's scope
 *     check, since the tree the device's reach is measured in is `org_units`,
 *     this Module's own record; and `findDeviceContext` by Maintenance's
 *     floor read, which needs the Site and Org Unit path the device is
 *     registered at to bound its own list of Work orders. All four are
 *     questions returning a value — null for "no such row" — over records
 *     this Module owns, which is clauses 1 and 2 exactly. Deliberately not
 *     exported with them: createFloorDevice, setEmployeePin, verifyPin,
 *     findCredentialForEmployeeNo and createIdentification, this Module's own
 *     writes and the secrets they handle (clause 1) — floor-routes.js reaches
 *     them directly, as a People route reaches any People service.
 *   - requirePermission — the role half of the authorisation model, as a
 *     middleware factory: `requirePermission('MTN_ASSETS_DISPLAY')` answers
 *     "may this Account use this function at all?" against the catalogue
 *     (ADR-0061). It crosses this boundary for the same reason `canAct` does
 *     and for no other: which functions an Account holds is People's own
 *     question, and a Module asking it must not reach into `./authorization`
 *     to ask. It is a middleware rather than a lookup because that is how a
 *     route uses it, exactly as `authenticate` and `requireActive` are — and
 *     it is *not* `requireAdmin` wearing a new name: requireAdmin still stays
 *     here (see below) because it reads a column, while this reads the
 *     editable roles and their codes.
 *   - OUTSIDE_GRANTED_ORG_UNITS — the exact 403 body every scope refusal
 *     already shares inside People (authorization.js, plant-routes.js); the
 *     one deliberate exception to "domain, not utility" (ADR-0006): it reads
 *     like a utility string but it is the canonical wording of the refusal
 *     People's own grant model produces, and a caller getting different
 *     sentences for the same refusal depending on which Module answered
 *     would itself be the real inconsistency.
 *
 * Deliberately NOT exported, and why: isAdmin, requireAdmin,
 * requireOrgUnitScope, requireSiteScope, grantedEntryPointIds,
 * orgUnitScopeFor, ROLES (all authorization.js) — `canSeeSite` used to be on
 * this list and comes off it as of #198 (see its own bullet above: raising a
 * Concern is a Site-level question, so it now has a caller outside People).
 * Maintenance's reads are Site-wide regardless of Grants (#55's rule,
 * ADR-0009's own reasoning extended to the second Module), so nothing in the
 * maintenance chain needs requireSiteScope/grantedEntryPointIds/
 * orgUnitScopeFor at all;
 * no Maintenance route is path-param-keyed on an Org Unit (see the canAct
 * bullet above), so requireOrgUnitScope has no caller; canAct already
 * short-circuits role `admin` internally, so requireAdmin/isAdmin have none
 * either, and ROLES is an input-validation concern local to People's own
 * Approval flow. Also not exported: every write in plant.js, directory.js,
 * service.js, skills.js, job-roles.js and floor-devices.js (clause 1 — a
 * second Module never writes People's own tables), and errors.js's
 * parseId/httpError/notFound/handleError/escapeLikePattern (clause 3 —
 * Maintenance gets its own small modules/maintenance/errors.js rather than
 * importing People's).
 */

const express = require('express');
const accountRoutes = require('./routes');
const plantRoutes = require('./plant-routes');
const directoryRoutes = require('./directory-routes');
const jobRoleRoutes = require('./job-role-routes');
const skillRoutes = require('./skill-routes');
const attendanceRoutes = require('./attendance-routes');
const trainingRoutes = require('./training-routes');
const signatureRoutes = require('./signature-routes');
const assessmentQuestionRoutes = require('./assessment-question-routes');
const assessmentRoutes = require('./assessment-routes');
const leaveRequestRoutes = require('./leave-requests-routes');
const costRateRoutes = require('./cost-rate-routes');
const privacyNoticeRoutes = require('./privacy-notice-routes');
const productCostRoutes = require('./product-cost-routes');
const floorRoutes = require('./floor-routes');
const floorTrainingRoutes = require('./floor-training-routes');
const floorAssessmentRoutes = require('./floor-assessment-routes');
const authRoutes = require('./auth-routes');
const roleRoutes = require('./role-routes');
const { authenticate, requireActive } = require('./middleware');
const { canAct, canActWithinOrgUnit, canSeeSite, safetyAuthorityOrgUnitIds, writeReachOrgUnitIds, readReachOrgUnitIds, grantedOrgUnitsWithin, requirePermission } = require('./authorization');
const { findOrgUnit, findSite } = require('./plant');
const { findEmployee } = require('./directory');
const {
  findDeviceByCredential,
  findDeviceContext,
  findValidIdentification,
  deviceReachesOrgUnit
} = require('./floor-devices');
const { OUTSIDE_GRANTED_ORG_UNITS } = require('./errors');
// This Module's own contribution to the tier board's registry (issue #251),
// beside the routers rather than among them: it is data src/index.js spreads
// into the assembled registry, not a piece of the HTTP surface.
const kpiRegistry = require('./kpi-registry');

const router = express.Router();
// Before the Account surface: role-routes.js names `/accounts/:id/roles`, and
// Express matches in mount order, so the more specific paths go first.
router.use(roleRoutes);
router.use(accountRoutes);
router.use(plantRoutes);
router.use(directoryRoutes);
router.use(jobRoleRoutes);
router.use(skillRoutes);
router.use(attendanceRoutes);
router.use(trainingRoutes);
router.use(assessmentQuestionRoutes);
router.use(assessmentRoutes);
router.use(signatureRoutes);
router.use(leaveRequestRoutes);
router.use(costRateRoutes);
router.use(privacyNoticeRoutes);
router.use(productCostRoutes);

// The floor surface: the device's own routes (floor-routes.js) and a Trainee's
// answer at the device (floor-training-routes.js, issue #293), one router so
// src/index.js still mounts a single `floorRouter` at `/api/maintenance`.
const floorRouter = express.Router();
floorRouter.use(floorRoutes);
floorRouter.use(floorTrainingRoutes);
floorRouter.use(floorAssessmentRoutes);

module.exports = {
  router,
  // Mounted at `/api/maintenance` by src/index.js, not at `/api/people` — see
  // the header above. It is a router, not a route file added to `router`.
  floorRouter,
  // Mounted at `/api/auth` by src/index.js (issue #268): sign-in is the door
  // every other route's token comes through, not a People resource.
  authRouter: authRoutes,
  kpiRegistry,
  authenticate,
  requireActive,
  canAct,
  canActWithinOrgUnit,
  canSeeSite,
  // ADR-0061's role half, for the Modules retrofitting `requirePermission`
  // onto the routes that still decide with a role comparison or a Grant alone.
  requirePermission,
  safetyAuthorityOrgUnitIds,
  writeReachOrgUnitIds,
  readReachOrgUnitIds,
  grantedOrgUnitsWithin,
  findOrgUnit,
  findSite,
  findEmployee,
  findDeviceByCredential,
  findDeviceContext,
  findValidIdentification,
  deviceReachesOrgUnit,
  OUTSIDE_GRANTED_ORG_UNITS
};
