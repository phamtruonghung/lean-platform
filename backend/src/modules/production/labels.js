/*
 * What a production tem says, read off the two DataMatrix symbols it carries
 * (the output declaration, issue raised on the board 2026-12-01).
 *
 * **One tem, two symbols.** The photographs the owner supplied settle the
 * layout: the carton tem for `PLAS8NN005TU120` reads, in one photograph,
 *
 *   *PLAS8NN005TU120*095L-32824*1800*PC*09*     the label's own fields
 *   *CX-40 X 30 X26*15987259*                   the label's own identity
 *
 * The first is the payload `planning` already knows — mã vật tư, lô, số lượng,
 * đơn vị, kho, in that order — and it is what `frontend/lib/platform/label_scan.dart`
 * reads for a Non-conformance. The second is two fields: a short description of
 * what is in the box and a serial number that is unique to that printed tem.
 * The same serial is also printed as Code 128 (`S15987259`), which is how the
 * photographs confirm the two symbols belong to one label rather than two.
 *
 * **The identity is read from the identity symbol, or from that printed serial.**
 * The identity symbol is the small one on the tem, and a camera frame does not
 * always resolve it — the bag tem's is a few millimetres across. Its Code 128
 * twin carries the same number, printed large, so a scan that yields only the
 * printed `S15986227` still names the tem. Only a bare `S` + digits is read that
 * way: the label's other linear codes (`Q100`, `7194-3475-3A`) are quantities and
 * lot fragments, and reading one as a serial would file a bag under a number no
 * tem was printed with.
 *
 * **The serial is the only thing that stops a tem being counted twice.** The
 * fields alone repeat — every bag of a batch carries the same mã and lô, and a
 * carton label's quantity is the same on every carton of that size — so a scan
 * keyed on them would accept the same physical bag over and over. The caller
 * therefore sends both symbols from one scan, and the service refuses a serial
 * it has already stored.
 *
 * **Why the two shapes are disjoint.** A label's fields payload has three or
 * more `*`-separated fields whose third is a quantity; an identity payload has
 * exactly two, the second a run of digits. No payload the plant prints can be
 * both, so one scan of one tem yields exactly one of each and nothing has to
 * guess which symbol it is holding. A payload that fits neither is refused
 * rather than read as "close enough" — see `readPair`.
 *
 * Deliberately tolerant about the surrounding `*`: the reader hands back the
 * symbol as printed, and a payload copied by hand sometimes loses one end.
 */

// A tem's identity serial: the number printed after the description. The
// planted labels print seven or eight digits (`15987259`, `15800525`); four is
// the floor, which keeps a short quantity from being mistaken for a serial
// while never refusing a real one.
const SERIAL = /^[0-9]{4,}$/;

// The serial as the Code 128 beside the identity symbol prints it: an `S` and
// the same digits. Anything else linear on the tem is a quantity (`Q1800`) or a
// lot fragment (`7194-3475-3A`), and neither is an identity.
const PRINTED_SERIAL = /^S([0-9]{4,})$/;

// The `*`-separated fields of a payload, trimmed, with the empty ends dropped.
// `null` when the text is not a payload at all or has an empty field inside it —
// an empty field is a broken print, not a value to read past.
function fieldsOf(raw) {
  if (typeof raw !== 'string') return null;
  const text = raw.replace(/^\uFEFF/, '').trim();
  if (text === '') return null;
  const parts = text.split('*').map((part) => part.trim());
  while (parts.length > 0 && parts[0] === '') parts.shift();
  while (parts.length > 0 && parts[parts.length - 1] === '') parts.pop();
  if (parts.length === 0) return null;
  if (parts.some((part) => part === '')) return null;
  return parts;
}

// The label's own fields: product code, batch, quantity, unit, warehouse.
// The unit and the warehouse are optional — a tem printed without them still
// names what is in the box — but the quantity is not: it is what tells a carton
// from a bag, so a payload without a readable positive quantity is refused
// rather than stored as zero.
function parseTem(raw) {
  const parts = fieldsOf(raw);
  if (parts === null || parts.length < 3) return null;
  const [productCode, batch, quantity, unit, warehouse] = parts;
  if (productCode === '' || batch === '') return null;
  const amount = Number(quantity);
  if (!Number.isFinite(amount) || amount <= 0) return null;
  return {
    raw: raw.trim(),
    productCode,
    batch,
    quantity: amount,
    unit: unit ?? null,
    warehouse: warehouse ?? null
  };
}

// The label's own identity: a short description and the serial the tem was
// printed with — or, when the small identity symbol did not resolve, the same
// serial as the Code 128 printed beside it (`S15987259`).
function parseLabelId(raw) {
  const text = typeof raw === 'string' ? raw.replace(/^\uFEFF/, '').trim() : '';
  const printed = PRINTED_SERIAL.exec(text);
  if (printed !== null) {
    return { raw: text, id: printed[1], description: null };
  }
  const parts = fieldsOf(raw);
  if (parts === null || parts.length !== 2) return null;
  const [description, id] = parts;
  if (description === '' || !SERIAL.test(id)) return null;
  return { raw: text, id, description };
}

// One scan's symbols read into the two things a declaration needs.
//
// A scan is one tem, and a tem carries both symbols, but a camera reports the
// codes it recognised in a frame rather than the label it was pointed at: one
// frame may hold only the fields payload and the next only the identity, and a
// shop-floor reader may send them one after the other. So this reads a list,
// keeps the first payload of each shape, and leaves the other side `null` when
// the scan did not produce it — the caller decides whether half a tem is enough
// for the act it is doing. It never invents one shape from the other.
function readPair(codes) {
  const list = Array.isArray(codes) ? codes : [];
  let tem = null;
  let labelId = null;
  for (const code of list) {
    if (tem === null) {
      const parsed = parseTem(code);
      if (parsed !== null) {
        tem = parsed;
        continue;
      }
    }
    if (labelId === null) {
      const parsed = parseLabelId(code);
      if (parsed !== null) labelId = parsed;
    }
  }
  return { tem, labelId };
}

module.exports = { parseTem, parseLabelId, readPair };
