/// Reading a production tem's two DataMatrix symbols (the "khai báo sản lượng"
/// card): the fields payload and the identity payload, as the owner's own
/// photographs of a printed tem decoded. Run with `flutter test`.
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/platform/label_scan.dart';

// The two symbols one carton tem decoded to, in one photograph.
const _fields = '*PLAS8NN005TU120*095L-32824*1800*PC*09*';
const _identity = '*CX-40 X 30 X26*15987259*';

void main() {
  test('an identity payload reads as a description and the tem\'s serial', () {
    final identity = LabelIdentity.read(_identity);
    expect(identity, isNotNull);
    expect(identity!.description, 'CX-40 X 30 X26');
    expect(identity.id, '15987259');
  });

  test('a fields payload is never read as an identity payload', () {
    expect(LabelIdentity.read(_fields), isNull);
  });

  test('a material-and-lot payload is not an identity payload either', () {
    // The MTU cutting tem beside its supplier sticker (ADR-0004): `*mã*lô*`
    // with no quantity. Its lot's hyphens keep it out.
    expect(LabelIdentity.read('*PLAS8NN010T0195.*095L-21614*'), isNull);
  });

  test('one scan of one tem yields both halves, in whichever order they were read', () {
    final pair = LabelPair.read([_fields, _identity]);
    expect(pair.isComplete, isTrue);
    expect(pair.fields!.productCode, 'PLAS8NN005TU120');
    expect(pair.fields!.batch, '095L-32824');
    // The fields payload's quantity is what tells a carton from a bag.
    expect(pair.fields!.quantity, '1800');
    expect(pair.identity!.id, '15987259');

    final reversed = LabelPair.read([_identity, _fields]);
    expect(reversed.fields!.productCode, 'PLAS8NN005TU120');
    expect(reversed.identity!.id, '15987259');
  });

  test('half a tem reads as half a tem, and the missing half stays null', () {
    expect(LabelPair.read([_fields]).identity, isNull);
    expect(LabelPair.read([_identity]).fields, isNull);
    expect(LabelPair.read(const []).isComplete, isFalse);
    expect(LabelPair.read(const ['not a tem']).isComplete, isFalse);
  });

  test('a bag\'s tem carries the same mã and lô as its carton, and its own serial', () {
    final bag = LabelPair.read(['*PLAS8NN005TU120*095L-32824*100*PC*09*', '*CX-40 X 30 X26*15987101*']);
    expect(bag.fields!.productCode, 'PLAS8NN005TU120');
    expect(bag.fields!.batch, '095L-32824');
    expect(bag.fields!.quantity, '100');
    expect(bag.identity!.id, '15987101');
  });
}
