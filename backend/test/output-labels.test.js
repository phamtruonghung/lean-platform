/*
 * What a production tem says — the two DataMatrix payloads, read by position
 * (see labels.js). Run: npm test
 *
 * The payloads are the two the owner's own photographs of a printed tem
 * decoded to, so a change to the reader fails against the plant's real labels
 * rather than against a fixture this file invented.
 */

const test = require('node:test');
const assert = require('node:assert');

const { parseTem, parseLabelId, readPair } = require('../src/modules/production/labels');

// The fields symbol on the carton tem photographed for this card.
const CARTON_TEM = '*PLAS8NN005TU120*095L-32824*1800*PC*09*';
// The identity symbol beside it on the same label.
const CARTON_ID = '*CX-40 X 30 X26*15987259*';
// The Shapping tem ADR-0004 records: a quantity with decimals and unit `M`.
const SHAPPING_TEM = '*PLAS8NN010*0949-62995*1000.000*M*09*';

test('a tem payload reads as mã, lô, quantity, unit and warehouse', () => {
  assert.deepStrictEqual(parseTem(CARTON_TEM), {
    raw: CARTON_TEM,
    productCode: 'PLAS8NN005TU120',
    batch: '095L-32824',
    quantity: 1800,
    unit: 'PC',
    warehouse: '09'
  });
});

test('a decimal quantity and a metre unit read as the label wrote them', () => {
  const tem = parseTem(SHAPPING_TEM);
  assert.strictEqual(tem.productCode, 'PLAS8NN010');
  assert.strictEqual(tem.batch, '0949-62995');
  assert.strictEqual(tem.quantity, 1000);
  assert.strictEqual(tem.unit, 'M');
});

test('a payload with no quantity is not a tem payload', () => {
  // The MTU cutting tem beside its supplier sticker, ADR-0004: `*mã*lô*` with
  // no quantity. Reading it as a tem would store a declaration of zero pieces.
  assert.strictEqual(parseTem('*PLAS8NN010T0195.*095L-21614*'), null);
  assert.strictEqual(parseTem('*PLAS8NN010*0949-62995*0*PC*09*'), null);
});

test('the identity payload reads as a description and a serial', () => {
  assert.deepStrictEqual(parseLabelId(CARTON_ID), {
    raw: CARTON_ID,
    description: 'CX-40 X 30 X26',
    id: '15987259'
  });
});

test('a tem payload is never read as an identity payload, and the other way round', () => {
  assert.strictEqual(parseLabelId(CARTON_TEM), null);
  assert.strictEqual(parseTem(CARTON_ID), null);
});

test('one scan of one tem yields both payloads, in whichever order the reader saw them', () => {
  assert.deepStrictEqual(readPair([CARTON_TEM, CARTON_ID]), {
    tem: parseTem(CARTON_TEM),
    labelId: parseLabelId(CARTON_ID)
  });
  assert.deepStrictEqual(readPair([CARTON_ID, CARTON_TEM]), {
    tem: parseTem(CARTON_TEM),
    labelId: parseLabelId(CARTON_ID)
  });
});

test('half a tem yields the half that was read, and the other side stays null', () => {
  assert.deepStrictEqual(readPair([CARTON_TEM]), { tem: parseTem(CARTON_TEM), labelId: null });
  assert.deepStrictEqual(readPair([CARTON_ID]), { tem: null, labelId: parseLabelId(CARTON_ID) });
  assert.deepStrictEqual(readPair([]), { tem: null, labelId: null });
  assert.deepStrictEqual(readPair(['not a tem']), { tem: null, labelId: null });
});

test('the reader tolerates a payload copied without its leading or trailing star', () => {
  assert.strictEqual(parseTem('PLAS8NN005TU120*095L-32824*1800*PC*09').productCode, 'PLAS8NN005TU120');
  assert.strictEqual(parseLabelId('CX-40 X 30 X26*15987259').id, '15987259');
});
