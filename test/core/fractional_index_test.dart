import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/core/utils/fractional_index.dart';

void main() {
  group('FractionalIndex', () {
    test('gera sequência estritamente crescente', () {
      final keys = FractionalIndex.generateSequence(40);
      for (var i = 1; i < keys.length; i++) {
        expect(
          keys[i - 1].compareTo(keys[i]),
          lessThan(0),
          reason: '${keys[i - 1]} deve ser menor que ${keys[i]}',
        );
      }
    });

    test('insere chaves intermediárias repetidamente sem colisão', () {
      var left = FractionalIndex.between(null, null);
      final right = FractionalIndex.between(left, null);

      for (var i = 0; i < 20; i++) {
        final mid = FractionalIndex.between(left, right);
        expect(left.compareTo(mid), lessThan(0));
        expect(mid.compareTo(right), lessThan(0));
        left = mid;
      }
    });

    test('gera chave anterior à primeira chave', () {
      final first = FractionalIndex.between(null, null);
      final before = FractionalIndex.between(null, first);
      expect(before.compareTo(first), lessThan(0));
    });
  });
}
