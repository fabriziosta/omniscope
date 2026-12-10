import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/core/brand_colors.dart';
import 'package:omniscope/data/settings/favorites_repository.dart';
import 'package:omniscope/widgets/asset_actions_menu.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<FavoritesRepository> pumpMenu(
    WidgetTester tester, {
    required String symbol,
    String? exchangeId,
  }) async {
    final favorites = FavoritesRepository();
    await tester.pumpWidget(
      ChangeNotifierProvider<FavoritesRepository>.value(
        value: favorites,
        child: ShadApp(
          theme: ShadThemeData(
            brightness: Brightness.light,
            colorScheme: BrandColors.lightScheme(),
          ),
          home: ColoredBox(
            color: const Color(0xFFFFFFFF),
            child: Center(
              child: AssetActionsMenu(symbol: symbol, exchangeId: exchangeId),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return favorites;
  }

  testWidgets('asset actions menu toggles favorites and invest interest', (
    tester,
  ) async {
    final favorites = await pumpMenu(tester, symbol: 'AAPL');

    await tester.tap(find.byIcon(LucideIcons.ellipsisVertical));
    await tester.pumpAndSettle();
    expect(find.text('Add to favorites'), findsOneWidget);
    expect(find.text('Ask agents'), findsOneWidget);
    expect(find.text('Add to invest interest'), findsOneWidget);

    await tester.tap(find.text('Add to favorites'));
    await tester.pumpAndSettle();
    expect(favorites.isFavorite('AAPL'), isTrue);

    await tester.tap(find.byIcon(LucideIcons.ellipsisVertical));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to invest interest'));
    await tester.pumpAndSettle();
    expect(favorites.isInvestInterest('AAPL'), isTrue);
  });

  testWidgets('crypto symbol Ask agents includes Spot primer', (tester) async {
    await pumpMenu(tester, symbol: 'BTC_USD', exchangeId: 'crypto_com');

    await tester.tap(find.byIcon(LucideIcons.ellipsisVertical));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask agents'));
    await tester.pumpAndSettle();

    expect(find.text('Spot primer'), findsOneWidget);
    expect(find.text('Investigate'), findsOneWidget);
    expect(find.text('Trade check'), findsOneWidget);
  });
}
