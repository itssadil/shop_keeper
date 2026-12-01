import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/utils/sales_filter.dart';
import 'package:shopkeeper/utils/stock_helper.dart';

List<Map<String, dynamic>> _catalog() => [
  {'name': 'Shoes', 'barcode': 'B1', 'stock': 5},
  {'name': 'Backpack', 'barcode': 'B2', 'stock': 0},
  {'name': 'Hat', 'barcode': 'B3', 'stock': 2},
  {'name': 'Twin', 'barcode': 'T1', 'stock': 1},
  {'name': 'Twin', 'barcode': 'T2', 'stock': 1},
];

int _stock(List products, String barcode) =>
    (products.firstWhere((p) => p['barcode'] == barcode) as Map)['stock']
        as int;

void main() {
  group('StockHelper matching', () {
    test('barcode wins over name', () {
      final products = _catalog();
      expect(
        StockHelper.findProductIndex({
          'name': 'Hat',
          'barcode': 'B1',
        }, products: products),
        0,
      );
    });

    test('falls back to a unique name when the barcode is unknown', () {
      final products = _catalog();
      expect(
        StockHelper.findProductIndex({
          'name': 'hat ',
          'barcode': 'GONE',
        }, products: products),
        2,
      );
    });

    test('ambiguous names never match', () {
      final products = _catalog();
      expect(
        StockHelper.findProductIndex({'name': 'Twin'}, products: products),
        -1,
      );
    });
  });

  group('StockHelper moves', () {
    test('replacing with a different product: +old, -new', () {
      final products = _catalog();
      final moves = [
        StockMove({'barcode': 'B1'}, 2), // 2 shoes back
        StockMove({'barcode': 'B3'}, -1), // 1 hat out
      ];
      expect(StockHelper.shortages(moves, products: products), isEmpty);
      StockHelper.apply(moves, products: products);
      expect(_stock(products, 'B1'), 7);
      expect(_stock(products, 'B3'), 1);
    });

    test('same product, different quantity nets out', () {
      final products = _catalog();
      // Customer swaps 2 shoes for 3 shoes: only 1 more leaves the shelf.
      final moves = [
        StockMove({'barcode': 'B1'}, 2),
        StockMove({'barcode': 'B1'}, -3),
      ];
      StockHelper.apply(moves, products: products);
      expect(_stock(products, 'B1'), 4);
    });

    test('shortage is reported against the netted amount', () {
      final products = _catalog();
      final moves = [
        StockMove({'barcode': 'B3'}, -3),
      ]; // only 2 hats
      expect(StockHelper.shortages(moves, products: products), hasLength(1));
      // Netting with returned hats makes it fine.
      final netted = [
        ...moves,
        StockMove({'barcode': 'B3'}, 1),
      ];
      expect(StockHelper.shortages(netted, products: products), isEmpty);
    });

    test('stock never goes below zero', () {
      final products = _catalog();
      StockHelper.apply([
        StockMove({'barcode': 'B2'}, -4),
      ], products: products);
      expect(_stock(products, 'B2'), 0);
    });

    test('discount rows and unknown items are ignored', () {
      final products = _catalog();
      StockHelper.apply([
        StockMove({'type': 'discount', 'barcode': 'B1'}, -1),
        StockMove({'barcode': 'NOPE', 'name': 'Nope'}, 5),
      ], products: products);
      expect(_stock(products, 'B1'), 5);
    });

    test('partial refund then void restores each unit exactly once', () {
      final products = _catalog();
      // Sold 3 shoes at checkout.
      StockHelper.apply(
        StockHelper.deductMoves([
          {'barcode': 'B1', 'quantity': 3},
        ]),
        products: products,
      );
      expect(_stock(products, 'B1'), 2);
      // Partial refund of 1: the sale now keeps 2.
      StockHelper.apply(
        StockHelper.restoreMoves([
          {'barcode': 'B1', 'quantity': 1},
        ]),
        products: products,
      );
      // Void restores what the sale still holds (2), not all 3.
      StockHelper.apply(
        StockHelper.restoreMoves([
          {'barcode': 'B1', 'quantity': 2},
        ]),
        products: products,
      );
      expect(_stock(products, 'B1'), 5);
    });
  });

  group('SalesFilter', () {
    final DateTime now = DateTime(2026, 11, 30, 15);
    Map sale(DateTime at) => {'completedAt': at, 'id': '1'};

    test('all matches everything, including undated sales', () {
      expect(SalesFilter.all.matches({}, now: now), isTrue);
    });

    test('today', () {
      const f = SalesFilter(option: SalesFilterOption.today);
      expect(f.matches(sale(DateTime(2026, 11, 30, 9)), now: now), isTrue);
      expect(f.matches(sale(DateTime(2026, 11, 29, 23)), now: now), isFalse);
    });

    test('this year', () {
      const f = SalesFilter(option: SalesFilterOption.thisYear);
      expect(f.matches(sale(DateTime(2026, 1, 1)), now: now), isTrue);
      expect(f.matches(sale(DateTime(2025, 12, 31)), now: now), isFalse);
    });

    test('custom range includes both end days', () {
      final f = SalesFilter(
        option: SalesFilterOption.custom,
        customRange: DateTimeRange(
          start: DateTime(2026, 11, 1),
          end: DateTime(2026, 11, 10),
        ),
      );
      expect(f.matches(sale(DateTime(2026, 11, 10, 23, 59)), now: now), isTrue);
      expect(f.matches(sale(DateTime(2026, 11, 11)), now: now), isFalse);
    });

    test('reads the checkout date from completedAt, then ISO strings', () {
      expect(
        SalesFilter.saleDate({'completedAt': '2026-11-30T10:00:00.000'}),
        DateTime(2026, 11, 30, 10),
      );
      expect(
        SalesFilter.saleDate({
          'id': '${DateTime(2026, 5, 1).millisecondsSinceEpoch}',
        }),
        DateTime(2026, 5, 1),
      );
    });
  });
}
