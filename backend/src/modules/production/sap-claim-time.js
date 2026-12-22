/*
 * Pure time rules of the SAP output claim pilot (issue #715, ADR-0077). No I/O.
 *
 * A "Production day" is a `production_date` of one of the Section's
 * shift_instances (the Site-local day the scan screen files output under). The
 * Section's Production days are passed in as 'YYYY-MM-DD' strings.
 */

const PLANT_TIME_ZONE = 'Asia/Ho_Chi_Minh';
const CLAIM_WINDOW_PRODUCTION_DAYS = 3;

const plantDateFormat = new Intl.DateTimeFormat('en-CA', {
  timeZone: PLANT_TIME_ZONE, year: 'numeric', month: '2-digit', day: '2-digit'
});

// The plant (Asia/Ho_Chi_Minh) calendar date of an instant, 'YYYY-MM-DD'.
function plantDate(instant) {
  return plantDateFormat.format(new Date(instant));
}

// The shift_instance a declared instant falls in ([startsAt, endsAt)), or null
// when none covers it (unfiled). Cancelled instances never take output.
// shiftInstances: [{ id, productionDate, startsAt, endsAt, status? }]
function shiftInstanceFor(declaredAt, shiftInstances) {
  const at = new Date(declaredAt).getTime();
  const found = shiftInstances.find(
    (si) => si.status !== 'cancelled' && new Date(si.startsAt).getTime() <= at && at < new Date(si.endsAt).getTime()
  );
  return found || null;
}

// The Production day an instant belongs to: the production_date of the
// shift_instance covering it, else the first Production day on or after its plant date.
function productionDayOf(instant, shiftInstances, productionDays) {
  const covering = shiftInstanceFor(instant, shiftInstances);
  if (covering) return covering.productionDate;
  const date = plantDate(instant);
  return [...productionDays].sort().find((day) => day >= date) || null;
}

// Whether the claim window of a load is open at `now`: it spans 3 Production
// days counted from the load's own Production day (day 1). Unknown Production
// days (not generated yet) cannot be counted, so a `now` beyond the known days
// stays open.
// shiftInstances: as above; productionDays: the Section's production_date values.
function isClaimWindowOpen({ loadedAt, now, shiftInstances = [], productionDays }) {
  const days = [...new Set(productionDays)].sort();
  const loadDay = productionDayOf(loadedAt, shiftInstances, days);
  if (loadDay === null) return false;
  const nowDate = plantDate(now);
  const elapsed = days.filter((day) => day >= loadDay && day <= nowDate).length;
  return nowDate >= loadDay && elapsed <= CLAIM_WINDOW_PRODUCTION_DAYS;
}

module.exports = {
  CLAIM_WINDOW_PRODUCTION_DAYS, plantDate, shiftInstanceFor, productionDayOf, isClaimWindowOpen
};
