import 'package:flutter_test/flutter_test.dart';
import 'package:veromaps/format.dart';
import 'package:veromaps/models.dart';

void main() {
  test('formats like the website', () {
    expect(fmtNum(12345), '12k');
    expect(fmtNum(1234), '1.2k');
    expect(fmtDist(850), '850 m');
    expect(fmtCoord(54.6872, 25.2797), '54.6872° N, 25.2797° E');
    expect(tidy('The Colosseum ( KOL-ə-SEE-əm; Italian: Colosseo [kolosˈsɛːo] ) is an  amphitheatre .'), 'The Colosseum is an amphitheatre.');
    expect(catOf('nature').label, 'Nature');
    expect(catOf('nope').id, 'other');
  });
}
