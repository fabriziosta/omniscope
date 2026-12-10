import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/core/brand_colors.dart';
import 'package:omniscope/data/market/models.dart';
import 'package:omniscope/data/settings/display_settings.dart';
import 'package:omniscope/data/settings/favorites_repository.dart';
import 'package:omniscope/widgets/quote_list_tile.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const quote = Quote(
    symbol: 'AAPL',
    name: 'Apple',
    price: 100,
    change: 1,
    changePercent: 0.01,
  );

  Future<FavoritesRepository> pumpTile(
    WidgetTester tester, {
    Quote tileQuote = quote,
    String? cryptoExchangeId,
    Size size = const Size(800, 600),
  }) async {
    final favorites = FavoritesRepository();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<FavoritesRepository>.value(value: favorites),
          ChangeNotifierProvider<DisplaySettings>.value(
            value: DisplaySettings(),
          ),
        ],
        child: ShadApp(
          theme: ShadThemeData(
            brightness: Brightness.light,
            colorScheme: BrandColors.lightScheme(),
          ),
          home: ColoredBox(
            color: const Color(0xFFFFFFFF),
            child: MediaQuery(
              data: MediaQueryData(size: size),
              child: Center(
                child: QuoteListTile(
                  quote: tileQuote,
                  cryptoExchangeId: cryptoExchangeId,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return favorites;
  }

  testWidgets('quote row keeps asset actions in the ⋯ menu on a wide window', (
    tester,
  ) async {
    final favorites = await pumpTile(tester);

    expect(find.byIcon(LucideIcons.ellipsisVertical), findsOneWidget);
    expect(find.byIcon(LucideIcons.chevronRight), findsNothing);
    expect(find.byIcon(LucideIcons.star), findsNothing);
    expect(find.byIcon(LucideIcons.starOff), findsNothing);
    expect(find.byIcon(LucideIcons.crosshair), findsNothing);
    expect(find.text('Add to favorites'), findsNothing);

    await tester.tap(find.byIcon(LucideIcons.ellipsisVertical));
    await tester.pumpAndSettle();

    expect(find.text('Add to favorites'), findsOneWidget);
    expect(find.text('Ask agents'), findsOneWidget);
    expect(find.text('Add to invest interest'), findsOneWidget);
    expect(find.text('Investigate'), findsNothing);

    await tester.tap(find.text('Add to favorites'));
    await tester.pumpAndSettle();
    expect(favorites.isFavorite('AAPL'), isTrue);
    expect(find.byIcon(LucideIcons.star), findsOneWidget);

    await tester.tap(find.byIcon(LucideIcons.ellipsisVertical));
    await tester.pumpAndSettle();
    expect(find.text('Remove from favorites'), findsOneWidget);

    await tester.tap(find.text('Add to invest interest'));
    await tester.pumpAndSettle();
    expect(favorites.isInvestInterest('AAPL'), isTrue);
    expect(find.byIcon(LucideIcons.crosshair), findsOneWidget);
    expect(find.byIcon(LucideIcons.star), findsOneWidget);

    await tester.tap(find.byIcon(LucideIcons.ellipsisVertical));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask agents'));
    await tester.pumpAndSettle();
    expect(find.text('Investigate'), findsOneWidget);
    expect(find.text('Trade check'), findsOneWidget);
    expect(find.text('Spot primer'), findsNothing);
  });

  testWidgets('crypto quote Ask agents includes Spot primer', (tester) async {
    await pumpTile(
      tester,
      tileQuote: const Quote(symbol: 'BTC_USD', price: 100),
      cryptoExchangeId: 'crypto_com',
      size: const Size(390, 844),
    );

    expect(find.byIcon(LucideIcons.chevronRight), findsNothing);

    await tester.tap(find.byIcon(LucideIcons.ellipsisVertical));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask agents'));
    await tester.pumpAndSettle();

    expect(find.text('Spot primer'), findsOneWidget);
    expect(find.text('Investigate'), findsOneWidget);
    expect(find.text('Trade check'), findsOneWidget);
  });
}
