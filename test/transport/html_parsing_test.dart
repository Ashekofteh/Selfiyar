import 'package:bahonar_nut/transport/html_parsing.dart';
import 'package:flutter_test/flutter_test.dart';

/// The portal's login flags and public key live in `<textarea>` elements, not
/// `<input>` elements. These tests pin the extractor to that shape.
void main() {
  group('textareaValue', () {
    test('reads a textarea by id', () {
      const html = '<textarea id="publicKeytxt" name="other">abc</textarea>';
      expect(textareaValue(html, 'publicKeytxt'), 'abc');
    });

    test('reads a textarea by name', () {
      const html = '<textarea name="loginSecurtxt" id="other">True</textarea>';
      expect(textareaValue(html, 'loginSecurtxt'), 'True');
    });

    test('reads a textarea that carries both id and name', () {
      const html =
          '<textarea name="loginSecurtxt" id="loginSecurtxt">True</textarea>';
      expect(textareaValue(html, 'loginSecurtxt'), 'True');
    });

    test('prefers the id when two textareas share the name', () {
      const html =
          '<textarea id="loginSecurtxt">True</textarea>'
          '<textarea name="loginSecurtxt">False</textarea>';
      expect(textareaValue(html, 'loginSecurtxt'), 'True');
    });

    test('reads multiline PEM content', () {
      const pem =
          '-----BEGIN PUBLIC KEY-----\n'
          'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA\n'
          'AQAB\n'
          '-----END PUBLIC KEY-----';
      final html =
          '<textarea name="publicKeytxt" id="publicKeytxt">$pem</textarea>';
      expect(textareaValue(html, 'publicKeytxt'), pem);
    });

    test('returns an empty string when the textarea is absent', () {
      expect(textareaValue('<html><body></body></html>', 'publicKeytxt'), '');
    });

    test('does not read an input with the same name', () {
      const html = '<input type="hidden" name="publicKeytxt" value="abc" />';
      expect(textareaValue(html, 'publicKeytxt'), '');
    });
  });
}
