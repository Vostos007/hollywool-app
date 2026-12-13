import 'package:flutter_test/flutter_test.dart';
import 'package:hollywool/src/models.dart';
import 'package:hollywool/src/search_text.dart';

void main() {
  test('money formats rubles with thin spaces', () {
    expect(const Money(68100).format(), '681 ₽');
    expect(const Money(135800).format(), '1 358 ₽');
    expect(const Money(1234567890).format(), '12 345 678,90 ₽');
    expect(const Money(139833).format(wholeRubles: true), '1\u202F398\u00A0₽');
  });

  test('swatch name drops the number', () {
    const s = YarnSwatch(label: '07 Пыльный шафрановый', number: '07');
    expect(s.name, 'Пыльный шафрановый');
  });

  test('keyboard layout swap', () {
    expect(layoutSwap('ghz;f'), 'пряжа');
    expect(layoutSwap('пряжа'), 'ghz;f');
    expect(layoutSwap('12'), isNull);
    expect(normalize(' Ёлка'), 'елка');
  });

  test('stock parsing', () {
    final s = StockInfo.fromJson({'level': 'low', 'quantity': 3});
    expect(s.level, StockLevel.low);
    expect(s.available, isTrue);
    expect(StockInfo.fromJson({'level': 'out_of_stock'}).available, isFalse);
  });
}
