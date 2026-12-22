/*
 * The Production Module's entry point (ADR-0006), created by issue #333 as the
 * first slice of the Shift handover (spec #332, ADR-0054).
 *
 * Two exports, neither of them a lookup:
 *
 *   - `router` is here because src/index.js mounts it under `/api/production`.
 *     src/index.js lives outside `modules/` and is not a cross-Module caller
 *     the boundary checker looks at, so like every Module's `router` it is how
 *     the Module becomes reachable over HTTP at all.
 *   - `kpiRegistry` (issue #340) is this Module's contribution to the tier
 *     board — `PRO_HANDOVER_COMPLETION` and `PRO_HANDOVER_ACK_MINUTES`, as
 *     ADR-0054 names them — spread into the one registry at src/index.js the
 *     way every other Module's is. It is a read-only value about records this
 *     Module owns, which ADR-0006 allows an entry point to expose;
 *     kpi-registry.js argues both entries.
 *
 * Nothing else is exported, and each absence is a decision rather than an
 * omission:
 *
 *   - No lookup about a handover is offered to another Module. Nothing outside
 *     Production asks one today; the day a sibling does, the question is added
 *     here, per ADR-0006's "questions, not commands".
 *   - No error plumbing. errors.js is this Module's own copy (see its header).
 *
 * What this Module requires from outside itself is People's entry point and
 * nothing else: handover-routes.js and output-routes.js ask `authenticate`,
 * `requireActive`, `requirePermission` and `canAct`, and read the Section and
 * the shift instance by ordinary SQL.
 *
 * output-routes.js is the second door, added for the output declaration (the
 * cartons and bags a shift scans into the Platform). It is a second route file
 * rather than more of handover-routes.js because it is a second act on a second
 * record: the handover is the transfer of responsibility at a shift boundary,
 * a declaration is what was produced during the shift, and neither writes the
 * other's tables.
 *
 * carton-qc-routes.js is the third door, added for the carton QC check (issue
 * #671): a QC inspector's confirmation of a carton and, later, a measurement of
 * one bag. It is its own route file rather than more of output-routes.js or
 * handover-routes.js because it is a third act by a different person under a
 * different gate: output-routes.js asks the Org Unit Grant of the operator or
 * supervisor who scanned, handover-routes.js the Team Leaders who sign the
 * boundary, while the inspector holds only `PRD_CARTON_QC_DISPLAY` /
 * `PRD_CARTON_QC_RECORD` and usually no Section Grant at all. It reads the
 * cartons and bags the output declaration wrote and writes only its own tables.
 *
 * bag-measurement-routes.js is the fourth door, added for the bag measurement
 * (issue #672): recording and cancelling one measurement sheet of a bag, under
 * the same two permissions as carton-qc-routes.js. It is its own file because
 * the measurement is its own record with its own service (bag-measurements.js);
 * the list and CSV of the next part are added there, not to the carton QC file.
 */

const express = require('express');
const handoverRoutes = require('./handover-routes');
const outputRoutes = require('./output-routes');
const cartonQcRoutes = require('./carton-qc-routes');
const bagMeasurementRoutes = require('./bag-measurement-routes');
const sapClaimRoutes = require('./sap-claim-routes');
const kpiRegistry = require('./kpi-registry');

const router = express.Router();
router.use(handoverRoutes);
router.use(outputRoutes);
router.use(cartonQcRoutes);
router.use(bagMeasurementRoutes);
router.use(sapClaimRoutes);

module.exports = { router, kpiRegistry };
