import 'package:flutter_test/flutter_test.dart';
import 'package:sakura_tv/services/iyk_runtime.dart';

void main() {
  test('IykRuntime extracts __iyk block safely on empty html', () {
    expect(IykRuntime.fromHtml('<html></html>'), isNull);
  });
}
