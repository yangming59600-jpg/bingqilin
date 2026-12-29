import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'models.dart';

/// SQLite 数据层。金额整数分；订单保存/删除/编辑在事务内回滚+应用库存，防重复扣减。
///
/// 多规格/分仓（v4）：
/// - product_skus：每商品多规格（名称、价格覆盖，null=跟随价格档位）；
/// - warehouses：仓库主数据；
/// - sku_stock：分仓存量，(product_id, sku_id, warehouse_id) 唯一，
///   sku_id=0 表示无规格、warehouse_id=0 表示未分仓；
/// - products.stock 是合计缓存（= SUM(sku_stock.qty)），
///   products.spec / products.warehouse 是规格串/仓库名缓存，
///   使未改造的页面（订单选品、统计、导出）口径不变；
///   有规格时库存以规格合计为准，无规格用原库存（即 sku_id=0 行）。
class DB {
  static Database? _db;
  // 备份/恢复表清单：新表必须同步加在这里（dumpAll/restoreAll/Backup.parse 共用）。
  static const tables = [
    'categories',
    'price_levels',
    'warehouses',
    'products',
    'product_prices',
    'product_skus',
    'sku_stock',
    'partners',
    'orders',
    'order_items',
    'payments',
    'stock_logs',
    'finance',
    'settings',
  ];

  static Future<Database> get db async {
    _db ??= await _open();
    return _db!;
  }

  static Future<Database> _open() async {
    final dir = await getDatabasesPath();
    return openDatabase(
      p.join(dir, 'zhihe.db'),
      version: 5,
      onCreate: (d, v) async {
        final b = d.batch();
        b.execute(
            'CREATE TABLE categories(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, kind TEXT NOT NULL)');
        b.execute(
            'CREATE TABLE price_levels(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, sort INTEGER DEFAULT 0, is_cost INTEGER DEFAULT 0)');
        b.execute(
            'CREATE TABLE products(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, sku TEXT DEFAULT \'\', category_id INTEGER, barcode TEXT DEFAULT \'\', stock REAL DEFAULT 0, image_path TEXT DEFAULT \'\', deleted INTEGER DEFAULT 0, created_at INTEGER DEFAULT 0, unit TEXT DEFAULT \'\', spec TEXT DEFAULT \'\', warehouse TEXT DEFAULT \'\', warehouse_id INTEGER)');
        b.execute(
            'CREATE TABLE product_prices(product_id INTEGER NOT NULL, level_id INTEGER NOT NULL, price_cents INTEGER DEFAULT 0, PRIMARY KEY(product_id, level_id))');
        b.execute(
            'CREATE TABLE partners(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, kind TEXT NOT NULL, category TEXT DEFAULT \'\', phone TEXT DEFAULT \'\', address TEXT DEFAULT \'\', remark TEXT DEFAULT \'\', default_level_id INTEGER, deleted INTEGER DEFAULT 0, created_at INTEGER DEFAULT 0)');
        // 注：prepared/shipped/color_tag 必须在建表时就有（旧 v3 onCreate 漏建，
        // 全新安装会缺列；v4 迁移对已装 v3 的库补列，见 onUpgrade）。
        b.execute(
            'CREATE TABLE orders(id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, partner_id INTEGER, partner_name TEXT DEFAULT \'\', date INTEGER NOT NULL, total_cents INTEGER DEFAULT 0, discount_cents INTEGER DEFAULT 0, paid_cents INTEGER DEFAULT 0, remark TEXT DEFAULT \'\', created_at INTEGER DEFAULT 0, tag TEXT DEFAULT \'\', freight_cents INTEGER DEFAULT 0, prepared INTEGER DEFAULT 0, shipped INTEGER DEFAULT 0, color_tag TEXT DEFAULT \'\')');
        b.execute(
            'CREATE TABLE order_items(id INTEGER PRIMARY KEY AUTOINCREMENT, order_id INTEGER NOT NULL, product_id INTEGER, product_name TEXT DEFAULT \'\', sku TEXT DEFAULT \'\', image_path TEXT DEFAULT \'\', qty REAL DEFAULT 0, price_cents INTEGER DEFAULT 0, cost_cents INTEGER DEFAULT 0, sku_id INTEGER, spec_name TEXT DEFAULT \'\', warehouse_id INTEGER, warehouse_name TEXT DEFAULT \'\', is_gift INTEGER DEFAULT 0)');
        b.execute(
            'CREATE TABLE payments(id INTEGER PRIMARY KEY AUTOINCREMENT, partner_id INTEGER, partner_name TEXT DEFAULT \'\', kind TEXT NOT NULL, amount_cents INTEGER DEFAULT 0, date INTEGER NOT NULL, remark TEXT DEFAULT \'\', order_id INTEGER)');
        b.execute(
            'CREATE TABLE stock_logs(id INTEGER PRIMARY KEY AUTOINCREMENT, product_id INTEGER, product_name TEXT DEFAULT \'\', delta REAL DEFAULT 0, stock_after REAL DEFAULT 0, reason TEXT DEFAULT \'\', date INTEGER NOT NULL, ref TEXT DEFAULT \'\', sku_id INTEGER, spec_name TEXT DEFAULT \'\', warehouse_id INTEGER, warehouse_name TEXT DEFAULT \'\')');
        b.execute(
            'CREATE TABLE finance(id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, category TEXT DEFAULT \'\', amount_cents INTEGER DEFAULT 0, date INTEGER NOT NULL, remark TEXT DEFAULT \'\')');
        b.execute('CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT)');
        await b.commit(noResult: true);
        await _createV4Tables(d);
        // 初始价格档位：进货成本（不可删）+ 零售价 + 批发价
        await d.insert('price_levels', {'name': '进货成本', 'sort': 0, 'is_cost': 1});
        await d.insert('price_levels', {'name': '零售价', 'sort': 1, 'is_cost': 0});
        await d.insert('price_levels', {'name': '批发价', 'sort': 2, 'is_cost': 0});
        await d.insert('categories', {'name': '默认分类', 'kind': 'product'});
        await d.insert('warehouses', {
          'name': '默认仓库',
          'remark': '',
          'sort': 0,
          'created_at': DateTime.now().millisecondsSinceEpoch,
        });
      },
      // v1 -> v2：商品加单位/规格/仓库，订单加标签/运费。
      // 已装旧版用户的库走这里迁移，数据与激活状态（settings）不动。
      onUpgrade: (d, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _addColumnIfMissing(
              d, 'products', 'unit', "TEXT DEFAULT ''");
          await _addColumnIfMissing(
              d, 'products', 'spec', "TEXT DEFAULT ''");
          await _addColumnIfMissing(
              d, 'products', 'warehouse', "TEXT DEFAULT ''");
          await _addColumnIfMissing(d, 'orders', 'tag', "TEXT DEFAULT ''");
          await _addColumnIfMissing(
              d, 'orders', 'freight_cents', 'INTEGER DEFAULT 0');
        }
        if (oldVersion < 3) {
          // v3：订单备货/发货状态、颜色标签（原版订单卡）
          await _addColumnIfMissing(
              d, 'orders', 'prepared', 'INTEGER DEFAULT 0');
          await _addColumnIfMissing(
              d, 'orders', 'shipped', 'INTEGER DEFAULT 0');
          await _addColumnIfMissing(
              d, 'orders', 'color_tag', "TEXT DEFAULT ''");
        }
        if (oldVersion < 4) {
          // v4：多规格 SKU + 仓库分仓。先补 v3 全新安装漏建的订单列，
          // 再建新表、加引用列，最后把旧单文本规格/仓库/库存回填进新表。
          await _addColumnIfMissing(
              d, 'orders', 'prepared', 'INTEGER DEFAULT 0');
          await _addColumnIfMissing(
              d, 'orders', 'shipped', 'INTEGER DEFAULT 0');
          await _addColumnIfMissing(
              d, 'orders', 'color_tag', "TEXT DEFAULT ''");
          await _createV4Tables(d);
          await _addColumnIfMissing(
              d, 'products', 'warehouse_id', 'INTEGER');
          await _addColumnIfMissing(d, 'order_items', 'sku_id', 'INTEGER');
          await _addColumnIfMissing(
              d, 'order_items', 'spec_name', "TEXT DEFAULT ''");
          await _addColumnIfMissing(
              d, 'order_items', 'warehouse_id', 'INTEGER');
          await _addColumnIfMissing(
              d, 'order_items', 'warehouse_name', "TEXT DEFAULT ''");
          await _addColumnIfMissing(d, 'stock_logs', 'sku_id', 'INTEGER');
          await _addColumnIfMissing(
              d, 'stock_logs', 'spec_name', "TEXT DEFAULT ''");
          await _addColumnIfMissing(
              d, 'stock_logs', 'warehouse_id', 'INTEGER');
          await _addColumnIfMissing(
              d, 'stock_logs', 'warehouse_name', "TEXT DEFAULT ''");
          await _backfillSkuWarehouse(d);
          // 旧库一个仓库都没有时给一个默认仓库，选仓库下拉不为空；
          // 不把旧商品擅自归到默认仓库（warehouse_id 保持 null=未分仓）。
          final wh = await d.query('warehouses', limit: 1);
          if (wh.isEmpty) {
            await d.insert('warehouses', {
              'name': '默认仓库',
              'remark': '',
              'sort': 0,
              'created_at': DateTime.now().millisecondsSinceEpoch,
            });
          }
        }
        if (oldVersion < 5) {
          // v5：开单赠品行标记。旧单默认 0（非赠品），金额/库存口径不变。
          await _addColumnIfMissing(
              d, 'order_items', 'is_gift', 'INTEGER DEFAULT 0');
        }
      },
    );
  }

  /// v4 新表（全新安装与迁移共用，IF NOT EXISTS 防重复）。
  static Future<void> _createV4Tables(DatabaseExecutor d) async {
    await d.execute(
        'CREATE TABLE IF NOT EXISTS warehouses(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, remark TEXT DEFAULT \'\', sort INTEGER DEFAULT 0, created_at INTEGER DEFAULT 0)');
    await d.execute(
        'CREATE TABLE IF NOT EXISTS product_skus(id INTEGER PRIMARY KEY AUTOINCREMENT, product_id INTEGER NOT NULL, name TEXT NOT NULL, price_cents INTEGER, sort INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0, created_at INTEGER DEFAULT 0)');
    await d.execute(
        'CREATE TABLE IF NOT EXISTS sku_stock(id INTEGER PRIMARY KEY AUTOINCREMENT, product_id INTEGER NOT NULL, sku_id INTEGER NOT NULL DEFAULT 0, warehouse_id INTEGER NOT NULL DEFAULT 0, qty REAL DEFAULT 0, UNIQUE(product_id, sku_id, warehouse_id))');
  }

  /// 按名称找仓库，没有则建（旧文本仓库/导入/恢复回填用）。返回仓库 id。
  static Future<int> _ensureWarehouse(DatabaseExecutor d, String name) async {
    final trimmed = name.trim();
    final r = await d.query('warehouses',
        where: 'name=?', whereArgs: [trimmed], limit: 1);
    if (r.isNotEmpty) return asInt(r.first['id']);
    final all = await d.query('warehouses');
    return d.insert('warehouses', {
      'name': trimmed,
      'remark': '',
      'sort': all.length,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// 旧数据回填：products.spec（单文本或「A / B」串）拆成 product_skus，
  /// products.warehouse 文本建成仓库，products.stock 落到 sku_stock 分仓行。
  /// 只处理还没有规格/分仓行的商品，重复执行安全（迁移与旧备份恢复共用）。
  /// 拆出的多个规格库存全记在第一个规格，其余为 0（旧数据无从分辨，
  /// 用户可在商品明细里再分配）；总量与迁移前一致。
  static Future<void> _backfillSkuWarehouse(DatabaseExecutor d) async {
    final products = await d.query('products');
    for (final pr in products) {
      final pid = asInt(pr['id']);
      final existingStock =
          await d.query('sku_stock', where: 'product_id=?', whereArgs: [pid]);
      final existingSkus = await d.query('product_skus',
          where: 'product_id=? AND deleted=0', whereArgs: [pid]);
      if (existingStock.isNotEmpty || existingSkus.isNotEmpty) continue;
      final stock = asDouble(pr['stock']);
      final warehouseText = asStr(pr['warehouse']).trim();
      int? warehouseId =
          pr['warehouse_id'] == null ? null : asInt(pr['warehouse_id']);
      if (warehouseId == null && warehouseText.isNotEmpty) {
        warehouseId = await _ensureWarehouse(d, warehouseText);
        await d.update('products', {'warehouse_id': warehouseId},
            where: 'id=?', whereArgs: [pid]);
      }
      final specNames = asStr(pr['spec'])
          .split(' / ')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (specNames.isEmpty) {
        if (stock != 0 || warehouseId != null) {
          await d.insert('sku_stock', {
            'product_id': pid,
            'sku_id': 0,
            'warehouse_id': warehouseId ?? 0,
            'qty': stock,
          });
        }
      } else {
        for (var i = 0; i < specNames.length; i++) {
          final skuId = await d.insert('product_skus', {
            'product_id': pid,
            'name': specNames[i],
            'price_cents': null,
            'sort': i,
            'deleted': 0,
            'created_at': asInt(pr['created_at']),
          });
          await d.insert('sku_stock', {
            'product_id': pid,
            'sku_id': skuId,
            'warehouse_id': warehouseId ?? 0,
            'qty': i == 0 ? stock : 0,
          });
        }
      }
    }
  }

  /// 迁移加列前先查 PRAGMA table_info，已有列则跳过（防重复加列报错，
  /// 也兼容手工/异常状态下部分列已存在的库）。
  static Future<void> _addColumnIfMissing(
      Database d, String table, String column, String type) async {
    final cols = await d.rawQuery('PRAGMA table_info($table)');
    final exists = cols.any((c) => asStr(c['name']) == column);
    if (!exists) {
      await d.execute('ALTER TABLE $table ADD COLUMN $column $type');
    }
  }

  // ---------- 通用 CRUD ----------
  static Future<List<Map<String, Object?>>> q(String table,
      {String? where, List<Object?>? whereArgs, String? order, int? limit}) async {
    final d = await db;
    return d.query(table, where: where, whereArgs: whereArgs, orderBy: order, limit: limit);
  }

  static Future<int> insert(String table, Map<String, Object?> row) async =>
      (await db).insert(table, row);

  static Future<int> update(String table, Map<String, Object?> row, int id) async =>
      (await db).update(table, row, where: 'id=?', whereArgs: [id]);

  static Future<int> delete(String table, int id) async =>
      (await db).delete(table, where: 'id=?', whereArgs: [id]);

  static Future<List<Map<String, Object?>>> raw(String sql, [List<Object?>? args]) async =>
      (await db).rawQuery(sql, args);

  // ---------- 设置 ----------
  static Future<String?> setting(String key) async {
    final r = await q('settings', where: 'key=?', whereArgs: [key]);
    return r.isEmpty ? null : asStr(r.first['value']);
  }

  static Future<void> setSetting(String key, String value) async {
    final d = await db;
    await d.insert('settings', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ---------- 价格档位 ----------
  static Future<List<Map<String, Object?>>> priceLevels() =>
      q('price_levels', order: 'sort ASC, id ASC');

  static Future<int?> costLevelId() async {
    final r = await q('price_levels', where: 'is_cost=1');
    return r.isEmpty ? null : asInt(r.first['id']);
  }

  static Future<Map<int, int>> productPrices(int productId) async {
    final r = await q('product_prices', where: 'product_id=?', whereArgs: [productId]);
    return {for (final e in r) asInt(e['level_id']): asInt(e['price_cents'])};
  }

  static Future<void> saveProductPrices(int productId, Map<int, int> prices) async {
    final d = await db;
    await d.transaction((txn) async {
      await txn.delete('product_prices', where: 'product_id=?', whereArgs: [productId]);
      for (final e in prices.entries) {
        await txn.insert('product_prices',
            {'product_id': productId, 'level_id': e.key, 'price_cents': e.value});
      }
    });
  }

  /// 删除档位：同时清掉各商品该档价格、客户默认档引用。
  static Future<void> deletePriceLevel(int id) async {
    final d = await db;
    await d.transaction((txn) async {
      await txn.delete('product_prices', where: 'level_id=?', whereArgs: [id]);
      await txn.update('partners', {'default_level_id': null},
          where: 'default_level_id=?', whereArgs: [id]);
      await txn.delete('price_levels', where: 'id=? AND is_cost=0', whereArgs: [id]);
    });
  }

  // ---------- 商品 ----------
  static Future<List<Map<String, Object?>>> products(
      {String keyword = '', int? categoryId, String order = 'id DESC'}) async {
    final where = <String>['deleted=0'];
    final args = <Object?>[];
    if (keyword.isNotEmpty) {
      // 规格名/仓库名也参与搜索（多规格后 spec/warehouse 缓存串仍覆盖，
      // EXISTS 再兜住缓存未同步的边缘情况）。
      where.add(
          '(name LIKE ? OR sku LIKE ? OR barcode LIKE ? OR spec LIKE ? OR warehouse LIKE ? OR unit LIKE ? '
          'OR id IN (SELECT product_id FROM product_skus WHERE deleted=0 AND name LIKE ?) '
          'OR id IN (SELECT ss.product_id FROM sku_stock ss JOIN warehouses w ON w.id=ss.warehouse_id WHERE w.name LIKE ?))');
      args.addAll([
        '%$keyword%',
        '%$keyword%',
        '%$keyword%',
        '%$keyword%',
        '%$keyword%',
        '%$keyword%',
        '%$keyword%',
        '%$keyword%'
      ]);
    }
    if (categoryId != null) {
      where.add('category_id=?');
      args.add(categoryId);
    }
    return q('products', where: where.join(' AND '), whereArgs: args, order: order);
  }

  /// 软删商品，历史订单快照不受影响（规格/分仓行保留，恢复商品时还在）。
  static Future<void> deleteProduct(int id) =>
      update('products', {'deleted': 1}, id).then((_) {});

  /// 盘点/调整总库存到 newQty。差额落到存量最大的分仓行（无行则建无规格行），
  /// 保证 SUM(sku_stock)=products.stock 不变式；规格分布需精确时在商品明细改。
  static Future<void> adjustStock(int productId, double newQty, String reason) async {
    final d = await db;
    await d.transaction((txn) async {
      final r = await txn.query('products', where: 'id=?', whereArgs: [productId]);
      if (r.isEmpty) return;
      final old = asDouble(r.first['stock']);
      final delta = newQty - old;
      if (delta != 0) {
        await _applyStockDelta(txn, productId, asStr(r.first['name']), delta,
            reason: reason,
            ref: 'adjust',
            dateMs: DateTime.now().millisecondsSinceEpoch);
      }
    });
  }

  // ---------- 仓库 ----------
  static Future<List<Map<String, Object?>>> warehouses() =>
      q('warehouses', order: 'sort ASC, id ASC');

  /// 各仓库存量合计与有货商品种数，按 warehouse_id（0=未分仓）。
  static Future<Map<int, ({double qty, int productCount})>>
      warehouseStockTotals() async {
    final rows = await raw(
        'SELECT warehouse_id AS wid, COALESCE(SUM(qty),0) AS q, '
        'COUNT(DISTINCT CASE WHEN qty!=0 THEN product_id END) AS c '
        'FROM sku_stock GROUP BY warehouse_id');
    return {
      for (final r in rows)
        asInt(r['wid']): (qty: asDouble(r['q']), productCount: asInt(r['c']))
    };
  }

  /// 新增仓库（重名返回已有 id，避免同名多仓）。返回仓库 id。
  static Future<int> addWarehouse(String name, {String remark = ''}) async {
    final d = await db;
    final id = await _ensureWarehouse(d, name);
    if (remark.trim().isNotEmpty) {
      await d.update('warehouses', {'remark': remark.trim()},
          where: 'id=?', whereArgs: [id]);
    }
    return id;
  }

  /// 改仓库名/备注，并同步受影响商品的 warehouse 缓存串。
  static Future<void> renameWarehouse(int id, String name,
      {String remark = ''}) async {
    final d = await db;
    await d.transaction((txn) async {
      await txn.update(
          'warehouses', {'name': name.trim(), 'remark': remark.trim()},
          where: 'id=?', whereArgs: [id]);
      final affected = await txn.rawQuery(
          'SELECT DISTINCT product_id AS pid FROM sku_stock WHERE warehouse_id=? '
          'UNION SELECT id AS pid FROM products WHERE warehouse_id=?',
          [id, id]);
      for (final r in affected) {
        await _syncWarehouseCache(txn, asInt(r['pid']));
      }
    });
  }

  /// 删除仓库：该仓存量移到未分仓（warehouse_id=0），商品主仓库引用清空，
  /// 历史订单/流水的仓库名快照保留。总库存不变。
  static Future<void> deleteWarehouse(int id) async {
    final d = await db;
    await d.transaction((txn) async {
      final affected = await txn.rawQuery(
          'SELECT DISTINCT product_id AS pid FROM sku_stock WHERE warehouse_id=? '
          'UNION SELECT id AS pid FROM products WHERE warehouse_id=?',
          [id, id]);
      // 移到未分仓可能与已有 (product, sku, 0) 行冲突：逐行合并数量。
      final rows = await txn.query('sku_stock',
          where: 'warehouse_id=?', whereArgs: [id]);
      for (final r in rows) {
        final pid = asInt(r['product_id']);
        final skuId = asInt(r['sku_id']);
        final exist = await txn.query('sku_stock',
            where: 'product_id=? AND sku_id=? AND warehouse_id=0',
            whereArgs: [pid, skuId]);
        if (exist.isEmpty) {
          await txn.update('sku_stock', {'warehouse_id': 0},
              where: 'id=?', whereArgs: [asInt(r['id'])]);
        } else {
          await txn.update(
              'sku_stock',
              {'qty': asDouble(exist.first['qty']) + asDouble(r['qty'])},
              where: 'id=?',
              whereArgs: [asInt(exist.first['id'])]);
          await txn.delete('sku_stock',
              where: 'id=?', whereArgs: [asInt(r['id'])]);
        }
      }
      await txn.update('products', {'warehouse_id': null},
          where: 'warehouse_id=?', whereArgs: [id]);
      await txn.delete('warehouses', where: 'id=?', whereArgs: [id]);
      for (final r in affected) {
        await _syncWarehouseCache(txn, asInt(r['pid']));
      }
    });
  }

  /// 按 sku_stock 实际分仓重算 products.warehouse 缓存串（去重、按仓库序）。
  static Future<void> _syncWarehouseCache(
      DatabaseExecutor d, int productId) async {
    final rows = await d.rawQuery(
        'SELECT DISTINCT w.name AS name FROM sku_stock ss '
        'JOIN warehouses w ON w.id=ss.warehouse_id '
        'WHERE ss.product_id=? ORDER BY w.sort ASC, w.id ASC',
        [productId]);
    var text = rows.map((r) => asStr(r['name'])).join('、');
    if (text.isEmpty) {
      final pr =
          await d.query('products', where: 'id=?', whereArgs: [productId]);
      final wid = pr.isEmpty ? null : pr.first['warehouse_id'];
      if (wid != null) {
        final w = await d.query('warehouses',
            where: 'id=?', whereArgs: [asInt(wid)], limit: 1);
        if (w.isNotEmpty) text = asStr(w.first['name']);
      }
    }
    await d.update('products', {'warehouse': text},
        where: 'id=?', whereArgs: [productId]);
  }

  // ---------- 多规格 SKU ----------
  /// 某商品的规格列表（每行含 stock=该规格各仓合计）。
  static Future<List<Map<String, Object?>>> productSkus(int productId) =>
      raw(
          'SELECT s.*, COALESCE(SUM(ss.qty),0) AS stock FROM product_skus s '
          'LEFT JOIN sku_stock ss ON ss.sku_id=s.id AND ss.product_id=s.product_id '
          'WHERE s.product_id=? AND s.deleted=0 GROUP BY s.id '
          'ORDER BY s.sort ASC, s.id ASC',
          [productId]);

  /// 全部商品的规格，按 product_id 分组（商品列表卡用，避免逐个查询）。
  static Future<Map<int, List<Map<String, Object?>>>> allProductSkus() async {
    final rows = await raw(
        'SELECT s.*, COALESCE(SUM(ss.qty),0) AS stock FROM product_skus s '
        'LEFT JOIN sku_stock ss ON ss.sku_id=s.id AND ss.product_id=s.product_id '
        'WHERE s.deleted=0 GROUP BY s.id ORDER BY s.sort ASC, s.id ASC');
    final out = <int, List<Map<String, Object?>>>{};
    for (final r in rows) {
      out.putIfAbsent(asInt(r['product_id']), () => []).add(r);
    }
    return out;
  }

  /// 分仓存量行（含规格名/仓库名），productId 为 null 时取全部。
  static Future<List<Map<String, Object?>>> skuStockRows(
      [int? productId]) async {
    return raw(
        'SELECT ss.*, COALESCE(s.name,\'\') AS spec_name, '
        'COALESCE(w.name,\'\') AS warehouse_name FROM sku_stock ss '
        'LEFT JOIN product_skus s ON s.id=ss.sku_id '
        'LEFT JOIN warehouses w ON w.id=ss.warehouse_id '
        '${productId == null ? '' : 'WHERE ss.product_id=?'} '
        'ORDER BY ss.product_id ASC, ss.sku_id ASC, ss.warehouse_id ASC',
        productId == null ? null : [productId]);
  }

  /// 保存商品（新建或编辑）含价格档位、多规格与分仓存量，单事务。
  /// skus 为空 = 无规格，用 stockQty + warehouseId（原库存口径）；
  /// skus 非空 = 库存以规格各仓合计为准（stockQty 忽略）。
  /// 同名规格多行（多仓）在此合并；被移除的旧规格软删（欠货历史不断链）。
  /// 总库存变化时写一条 stock_logs（reason 可指定，导入用）。
  static Future<int> saveProduct({
    int? id,
    required String name,
    String sku = '',
    int? categoryId,
    String barcode = '',
    String unit = '',
    String imagePath = '',
    int? warehouseId,
    double stockQty = 0,
    Map<int, int> prices = const {},
    List<ProductSkuDraft> skus = const [],
    String reason = '编辑商品调整库存',
  }) async {
    final d = await db;
    return d.transaction((txn) async {
      // 合并同名规格（多仓多行）：保留首个已有 id、首个非空价格覆盖，
      // 同规格同仓库数量相加。
      final merged = <String,
          ({int? id, int? priceCents, Map<int, double> byWarehouse})>{};
      final order = <String>[];
      for (final s in skus) {
        final n = s.name.trim();
        if (n.isEmpty) continue;
        var m = merged[n];
        if (m == null) {
          m = (id: s.id, priceCents: s.priceCents, byWarehouse: {});
          merged[n] = m;
          order.add(n);
        } else if (m.id == null && s.id != null) {
          m = (id: s.id, priceCents: m.priceCents, byWarehouse: m.byWarehouse);
          merged[n] = m;
        }
        if (merged[n]!.priceCents == null && s.priceCents != null) {
          final cur = merged[n]!;
          merged[n] =
              (id: cur.id, priceCents: s.priceCents, byWarehouse: cur.byWarehouse);
        }
        final wid = s.warehouseId ?? 0;
        merged[n]!.byWarehouse[wid] =
            (merged[n]!.byWarehouse[wid] ?? 0) + s.qty;
      }
      final hasSkus = order.isNotEmpty;
      final total = hasSkus
          ? merged.values.fold<double>(
              0,
              (sum, m) =>
                  sum + m.byWarehouse.values.fold<double>(0, (a, b) => a + b))
          : stockQty;
      // 主仓库：无规格用所选；有规格用第一个实际分仓（全未分仓则 null）。
      int? mainWarehouseId = warehouseId;
      if (hasSkus) {
        mainWarehouseId = null;
        for (final n in order) {
          for (final wid in merged[n]!.byWarehouse.keys) {
            if (wid != 0) {
              mainWarehouseId = wid;
              break;
            }
          }
          if (mainWarehouseId != null) break;
        }
      }
      final row = <String, Object?>{
        'name': name.trim(),
        'sku': sku.trim(),
        'category_id': categoryId,
        'barcode': barcode.trim(),
        'unit': unit.trim(),
        'image_path': imagePath,
        'stock': total,
        'spec': specString(order),
        'warehouse_id': mainWarehouseId,
      };
      int productId;
      var oldTotal = 0.0;
      if (id == null) {
        row['deleted'] = 0;
        row['created_at'] = DateTime.now().millisecondsSinceEpoch;
        productId = await txn.insert('products', row);
      } else {
        final old =
            await txn.query('products', where: 'id=?', whereArgs: [id]);
        if (old.isNotEmpty) oldTotal = asDouble(old.first['stock']);
        await txn.update('products', row, where: 'id=?', whereArgs: [id]);
        productId = id;
      }
      // 价格档位
      await txn.delete('product_prices',
          where: 'product_id=?', whereArgs: [productId]);
      for (final e in prices.entries) {
        await txn.insert('product_prices', {
          'product_id': productId,
          'level_id': e.key,
          'price_cents': e.value,
        });
      }
      // 规格：保留的更新/复活，新增的插入，移除的软删
      final existing = await txn.query('product_skus',
          where: 'product_id=?', whereArgs: [productId]);
      final keptIds = <int>{};
      final skuIdByName = <String, int>{};
      for (var i = 0; i < order.length; i++) {
        final n = order[i];
        final m = merged[n]!;
        final values = <String, Object?>{
          'product_id': productId,
          'name': n,
          'price_cents': m.priceCents,
          'sort': i,
          'deleted': 0,
        };
        int skuId;
        final reusable = m.id != null &&
            existing.any((e) => asInt(e['id']) == m.id);
        if (reusable) {
          skuId = m.id!;
          await txn.update('product_skus', values,
              where: 'id=?', whereArgs: [skuId]);
        } else {
          values['created_at'] = DateTime.now().millisecondsSinceEpoch;
          skuId = await txn.insert('product_skus', values);
        }
        keptIds.add(skuId);
        skuIdByName[n] = skuId;
      }
      for (final e in existing) {
        final eid = asInt(e['id']);
        if (!keptIds.contains(eid) && asInt(e['deleted']) == 0) {
          await txn.update('product_skus', {'deleted': 1},
              where: 'id=?', whereArgs: [eid]);
        }
      }
      // 分仓存量整表替换为本次编辑结果
      await txn.delete('sku_stock',
          where: 'product_id=?', whereArgs: [productId]);
      if (hasSkus) {
        for (final n in order) {
          for (final e in merged[n]!.byWarehouse.entries) {
            await txn.insert('sku_stock', {
              'product_id': productId,
              'sku_id': skuIdByName[n],
              'warehouse_id': e.key,
              'qty': e.value,
            });
          }
        }
      } else {
        await txn.insert('sku_stock', {
          'product_id': productId,
          'sku_id': 0,
          'warehouse_id': warehouseId ?? 0,
          'qty': stockQty,
        });
      }
      await _syncWarehouseCache(txn, productId);
      if (total != oldTotal) {
        String warehouseName = '';
        if (mainWarehouseId != null) {
          final w = await txn.query('warehouses',
              where: 'id=?', whereArgs: [mainWarehouseId], limit: 1);
          if (w.isNotEmpty) warehouseName = asStr(w.first['name']);
        }
        await txn.insert('stock_logs', {
          'product_id': productId,
          'product_name': name.trim(),
          'delta': total - oldTotal,
          'stock_after': total,
          'reason': id == null && reason == '编辑商品调整库存'
              ? '初始化库存'
              : reason,
          'date': DateTime.now().millisecondsSinceEpoch,
          'ref': id == null ? 'init' : 'adjust',
          'sku_id': null,
          'spec_name': specString(order),
          'warehouse_id': mainWarehouseId,
          'warehouse_name': warehouseName,
        });
      }
      return productId;
    });
  }

  // ---------- 客户 / 供应商 ----------
  static Future<List<Map<String, Object?>>> partners(String kind,
      {String keyword = '', String category = ''}) async {
    final where = <String>['kind=?', 'deleted=0'];
    final args = <Object?>[kind];
    if (keyword.isNotEmpty) {
      where.add('(name LIKE ? OR phone LIKE ?)');
      args.addAll(['%$keyword%', '%$keyword%']);
    }
    if (category.isNotEmpty) {
      where.add('category=?');
      args.add(category);
    }
    return q('partners', where: where.join(' AND '), whereArgs: args, order: 'id DESC');
  }

  /// 软删往来单位：历史订单保留 partner_name 快照，账不丢。
  static Future<void> deletePartner(int id) =>
      update('partners', {'deleted': 1}, id).then((_) {});

  /// 欠款：客户=销售应收-退货-已收-收款记录；供应商=进货应付-退货-已付-付款记录。
  /// 应收/应付含运费（orderDueCents）。结果为负即余额（客户充值/供应商预付多于消费）。
  static Future<int> partnerDebt(int partnerId, String kind) async {
    final isCust = kind == 'customer';
    final mainKind = isCust ? OrderKind.sale : OrderKind.purchase;
    final retKind = isCust ? OrderKind.saleReturn : OrderKind.purchaseReturn;
    final payKind = isCust ? 'receive' : 'pay';
    var debt = 0;
    final orders = await q('orders', where: 'partner_id=?', whereArgs: [partnerId]);
    for (final o in orders) {
      final net = orderDueCents(o);
      if (o['kind'] == mainKind) debt += net - asInt(o['paid_cents']);
      if (o['kind'] == retKind) debt -= net - asInt(o['paid_cents']);
    }
    final pays = await q('payments',
        where: 'partner_id=? AND kind=? AND order_id IS NULL',
        whereArgs: [partnerId, payKind]);
    for (final p in pays) {
      debt -= asInt(p['amount_cents']);
    }
    return debt;
  }

  // ---------- 订单 ----------
  static Future<List<Map<String, Object?>>> orders(
      {List<String>? kinds,
      int? partnerId,
      int? fromMs,
      int? toMs,
      String keyword = '',
      String partnerKeyword = '',
      String productKeyword = '',
      String? tag,
      String order = 'date DESC, id DESC'}) async {
    final where = <String>[];
    final args = <Object?>[];
    if (kinds != null && kinds.isNotEmpty) {
      where.add('kind IN (${List.filled(kinds.length, '?').join(',')})');
      args.addAll(kinds);
    }
    if (partnerId != null) {
      where.add('partner_id=?');
      args.add(partnerId);
    }
    if (fromMs != null) {
      where.add('date>=?');
      args.add(fromMs);
    }
    if (toMs != null) {
      where.add('date<=?');
      args.add(toMs);
    }
    if (tag != null) {
      where.add('tag=?');
      args.add(tag);
    }
    if (keyword.isNotEmpty) {
      where.add(
          "(partner_name LIKE ? OR remark LIKE ? OR tag LIKE ? OR id IN (SELECT order_id FROM order_items WHERE product_name LIKE ? OR sku LIKE ?))");
      args.addAll(
          ['%$keyword%', '%$keyword%', '%$keyword%', '%$keyword%', '%$keyword%']);
    }
    if (partnerKeyword.isNotEmpty) {
      where.add('partner_name LIKE ?');
      args.add('%$partnerKeyword%');
    }
    if (productKeyword.isNotEmpty) {
      where.add(
          'id IN (SELECT order_id FROM order_items WHERE product_name LIKE ? OR sku LIKE ?)');
      args.addAll(['%$productKeyword%', '%$productKeyword%']);
    }
    return q('orders',
        where: where.isEmpty ? null : where.join(' AND '), whereArgs: args, order: order);
  }

  static Future<List<Map<String, Object?>>> orderItems(int orderId) =>
      q('order_items', where: 'order_id=?', whereArgs: [orderId], order: 'id ASC');

  /// 一批订单的明细，按 order_id 分组（订单卡片用，避免逐单查询）。
  static Future<Map<int, List<Map<String, Object?>>>> orderItemsFor(
      List<int> orderIds) async {
    final out = <int, List<Map<String, Object?>>>{};
    if (orderIds.isEmpty) return out;
    final rows = await raw(
        'SELECT * FROM order_items WHERE order_id IN (${List.filled(orderIds.length, '?').join(',')}) ORDER BY id ASC',
        orderIds);
    for (final r in rows) {
      out.putIfAbsent(asInt(r['order_id']), () => []).add(r);
    }
    return out;
  }

  /// 商品销量（销售数量 - 销售退货数量），按 product_id。
  static Future<Map<int, double>> productSalesQty() async {
    final rows = await raw(
        "SELECT oi.product_id AS pid, SUM(CASE WHEN o.kind='sale' THEN oi.qty ELSE -oi.qty END) AS q "
        "FROM order_items oi JOIN orders o ON o.id=oi.order_id "
        "WHERE oi.product_id IS NOT NULL AND o.kind IN ('sale','sale_return') GROUP BY oi.product_id");
    return {for (final r in rows) asInt(r['pid']): asDouble(r['q'])};
  }

  /// 商品欠货数：未备货销售单中的数量，按 product_id。
  static Future<Map<int, double>> productOwedQty() async {
    final rows = await raw(
        "SELECT oi.product_id AS pid, SUM(oi.qty) AS q FROM order_items oi "
        "JOIN orders o ON o.id=oi.order_id "
        "WHERE oi.product_id IS NOT NULL AND o.kind='sale' AND COALESCE(o.prepared,0)=0 "
        "GROUP BY oi.product_id");
    return {for (final r in rows) asInt(r['pid']): asDouble(r['q'])};
  }

  /// 每规格欠货数：未备货销售单中的数量，按 sku_id（product_skus.id）。
  /// 订单明细保存时已落规格快照（选了规格用所选，未选按库存落点自动归属），
  /// 故每个规格的欠货都可算；已软删规格的欠货仍按其 id 计入。
  static Future<Map<int, double>> skuOwedQty() async {
    final rows = await raw(
        "SELECT oi.sku_id AS sid, SUM(oi.qty) AS q FROM order_items oi "
        "JOIN orders o ON o.id=oi.order_id "
        "WHERE oi.sku_id IS NOT NULL AND o.kind='sale' AND COALESCE(o.prepared,0)=0 "
        "GROUP BY oi.sku_id");
    return {for (final r in rows) asInt(r['sid']): asDouble(r['q'])};
  }

  /// 往来单位欠货数与累计金额：客户=未备货销售数量/销售应收净额；
  /// 供应商=未到货进货数量/进货应付净额。按 partner_id。
  static Future<Map<int, ({double owedQty, int amountCents})>>
      partnerAggregates(String kind) async {
    final isCust = kind == 'customer';
    final mainKind = isCust ? OrderKind.sale : OrderKind.purchase;
    final retKind = isCust ? OrderKind.saleReturn : OrderKind.purchaseReturn;
    final out = <int, ({double owedQty, int amountCents})>{};
    final orders = await q('orders',
        where: 'partner_id IS NOT NULL AND kind IN (?,?)',
        whereArgs: [mainKind, retKind]);
    final owedOrderIds = <int>[];
    final orderPartner = <int, int>{};
    for (final o in orders) {
      final pid = asInt(o['partner_id']);
      final cur = out[pid] ?? (owedQty: 0.0, amountCents: 0);
      final due = orderDueCents(o);
      out[pid] = (
        owedQty: cur.owedQty,
        amountCents:
            cur.amountCents + (o['kind'] == mainKind ? due : -due)
      );
      if (o['kind'] == mainKind &&
          asInt(o[isCust ? 'prepared' : 'shipped']) == 0) {
        owedOrderIds.add(asInt(o['id']));
        orderPartner[asInt(o['id'])] = pid;
      }
    }
    if (owedOrderIds.isNotEmpty) {
      final rows = await raw(
          'SELECT order_id, SUM(qty) AS q FROM order_items WHERE order_id IN (${List.filled(owedOrderIds.length, '?').join(',')}) GROUP BY order_id',
          owedOrderIds);
      for (final r in rows) {
        final pid = orderPartner[asInt(r['order_id'])];
        if (pid == null) continue;
        final cur = out[pid] ?? (owedQty: 0.0, amountCents: 0);
        out[pid] = (
          owedQty: cur.owedQty + asDouble(r['q']),
          amountCents: cur.amountCents
        );
      }
    }
    return out;
  }

  /// 保存订单（新建或编辑）。事务内：编辑先回滚旧单库存，再应用新单，防重复扣减。
  /// 返回订单 id。total 由明细自动算。
  static Future<int> saveOrder({
    int? id,
    required String kind,
    int? partnerId,
    required String partnerName,
    required int dateMs,
    required int discountCents,
    required int paidCents,
    required String remark,
    required List<OrderItemDraft> items,
    String tag = '',
    int freightCents = 0,
    String colorTag = '',
  }) async {
    final d = await db;
    return d.transaction((txn) async {
      if (id != null) {
        await _rollbackOrderStock(txn, id);
        await txn.delete('order_items', where: 'order_id=?', whereArgs: [id]);
      }
      final total = items.fold<int>(0, (s, e) => s + e.amountCents);
      final row = <String, Object?>{
        'kind': kind,
        'partner_id': partnerId,
        'partner_name': partnerName,
        'date': dateMs,
        'total_cents': total,
        'discount_cents': discountCents,
        'paid_cents': paidCents,
        'remark': remark,
        'tag': tag,
        'freight_cents': freightCents,
        'color_tag': colorTag,
      };
      int orderId;
      if (id == null) {
        row['created_at'] = DateTime.now().millisecondsSinceEpoch;
        orderId = await txn.insert('orders', row);
      } else {
        await txn.update('orders', row, where: 'id=?', whereArgs: [id]);
        orderId = id;
      }
      final sign = OrderKind.stockSign(kind);
      for (final it in items) {
        // 先落库存拿到实际规格/仓库落点，再把落点快照写进明细：
        // 每规格欠货按此快照算，删单/改单回滚也按此快照精确还原。
        var snapSkuId = it.skuId;
        var snapSpecName = it.specName;
        var snapWarehouseId = it.warehouseId;
        var snapWarehouseName = '';
        if (it.productId != null) {
          final snap = await _applyStockDelta(
              txn, it.productId!, it.productName, sign * it.qty,
              reason: '${OrderKind.label(kind)}#$orderId',
              ref: '${OrderKind.label(kind)}#$orderId',
              dateMs: dateMs,
              skuId: it.skuId,
              warehouseId: it.warehouseId,
              specName: it.specName);
          snapSkuId = snap.skuId;
          snapSpecName = snap.specName;
          snapWarehouseId = snap.warehouseId;
          snapWarehouseName = snap.warehouseName;
        }
        await txn.insert('order_items', {
          'order_id': orderId,
          'product_id': it.productId,
          'product_name': it.productName,
          'sku': it.sku,
          'image_path': it.imagePath,
          'qty': it.qty,
          // 赠品行单价落库强制 0 元，金额不计；库存已在上方按数量扣/入。
          'price_cents': it.isGift ? 0 : it.priceCents,
          'is_gift': it.isGift ? 1 : 0,
          'cost_cents': it.costCents,
          'sku_id': snapSkuId,
          'spec_name': snapSpecName,
          'warehouse_id': snapWarehouseId,
          'warehouse_name': snapWarehouseName,
        });
      }
      return orderId;
    });
  }

  static Future<void> deleteOrder(int id) async {
    final d = await db;
    await d.transaction((txn) async {
      await _rollbackOrderStock(txn, id);
      await txn.delete('order_items', where: 'order_id=?', whereArgs: [id]);
      await txn.delete('payments', where: 'order_id=?', whereArgs: [id]);
      await txn.delete('orders', where: 'id=?', whereArgs: [id]);
    });
  }

  static Future<void> _rollbackOrderStock(Transaction txn, int orderId) async {
    final o = await txn.query('orders', where: 'id=?', whereArgs: [orderId]);
    if (o.isEmpty) return;
    final sign = OrderKind.stockSign(asStr(o.first['kind']));
    final items =
        await txn.query('order_items', where: 'order_id=?', whereArgs: [orderId]);
    for (final it in items) {
      final pid = it['product_id'];
      if (pid != null) {
        // 按明细保存时的规格/仓库快照精确回滚到原分仓行；
        // v4 前的旧单无快照（sku_id 为 null），走自动落点，总量仍正确。
        await _applyStockDelta(
            txn, asInt(pid), asStr(it['product_name']),
            -sign * asDouble(it['qty']),
            reason: '回滚订单#$orderId',
            ref: '回滚订单#$orderId',
            dateMs: DateTime.now().millisecondsSinceEpoch,
            skuId: it['sku_id'] == null ? null : asInt(it['sku_id']),
            warehouseId:
                it['warehouse_id'] == null ? null : asInt(it['warehouse_id']),
            specName: asStr(it['spec_name']),
            // 有快照就精确回原分仓行（null 仓=未分仓）；无快照的旧单自动落点
            exactBucket:
                it['sku_id'] != null || it['warehouse_id'] != null);
      }
    }
  }

  /// 库存增减落到一条 sku_stock 分仓行，并同步 products.stock 合计缓存、
  /// 写带规格/仓库快照的 stock_logs。返回实际落点快照。
  ///
  /// 落点规则：指定 skuId（且属该商品）用该规格；指定 warehouseId 用该仓；
  /// 都未指定时出库从存量最大的分仓行扣、入库进第一个规格（无规格进无规格行）
  /// 的主仓库行。开单页选了规格/仓库后传 skuId/warehouseId 即精确落点。
  static Future<
      ({int? skuId, String specName, int? warehouseId, String warehouseName})>
      _applyStockDelta(
    Transaction txn,
    int productId,
    String name,
    double delta, {
    required String reason,
    required String ref,
    required int dateMs,
    int? skuId,
    int? warehouseId,
    String specName = '',
    bool exactBucket = false,
  }) async {
    final r = await txn.query('products', where: 'id=?', whereArgs: [productId]);
    if (r.isEmpty) {
      return (
        skuId: skuId,
        specName: specName,
        warehouseId: warehouseId,
        warehouseName: ''
      );
    }
    final product = r.first;
    final mainWarehouseId =
        product['warehouse_id'] == null ? 0 : asInt(product['warehouse_id']);
    final activeSkus = await txn.query('product_skus',
        where: 'product_id=? AND deleted=0',
        whereArgs: [productId],
        orderBy: 'sort ASC, id ASC');
    var rows = await txn.query('sku_stock',
        where: 'product_id=?', whereArgs: [productId]);
    // 边缘兜底：有总库存却无分仓行（异常/旧数据漏回填）先补基线行，
    // 否则合计重算会把原库存丢掉。
    if (rows.isEmpty && asDouble(product['stock']) != 0) {
      await txn.insert('sku_stock', {
        'product_id': productId,
        'sku_id': activeSkus.isEmpty ? 0 : asInt(activeSkus.first['id']),
        'warehouse_id': mainWarehouseId,
        'qty': asDouble(product['stock']),
      });
      rows = await txn.query('sku_stock',
          where: 'product_id=?', whereArgs: [productId]);
    }

    Map<String, Object?>? maxRow(Iterable<Map<String, Object?>> candidates) {
      Map<String, Object?>? best;
      for (final row in candidates) {
        if (best == null ||
            asDouble(row['qty']) > asDouble(best['qty']) ||
            (asDouble(row['qty']) == asDouble(best['qty']) &&
                asInt(row['sku_id']) < asInt(best['sku_id']))) {
          best = row;
        }
      }
      return best;
    }

    int targetSku;
    int targetWarehouse;
    String targetSpecName = specName;
    Map<String, Object?>? specifiedSku;
    if (skuId != null) {
      final found = await txn.query('product_skus',
          where: 'id=? AND product_id=?', whereArgs: [skuId, productId]);
      if (found.isNotEmpty) specifiedSku = found.first;
    }
    if (exactBucket) {
      targetSku = skuId ?? 0;
      targetWarehouse = warehouseId ?? 0;
      if (specifiedSku != null) {
        targetSpecName = asStr(specifiedSku['name']);
      }
    } else if (specifiedSku != null) {
      targetSku = asInt(specifiedSku['id']);
      targetSpecName = asStr(specifiedSku['name']);
      if (warehouseId != null) {
        targetWarehouse = warehouseId;
      } else {
        final best = maxRow(rows.where((e) => asInt(e['sku_id']) == targetSku));
        targetWarehouse =
            best == null ? mainWarehouseId : asInt(best['warehouse_id']);
      }
    } else if (warehouseId != null) {
      targetWarehouse = warehouseId;
      final best =
          maxRow(rows.where((e) => asInt(e['warehouse_id']) == warehouseId));
      targetSku = best != null
          ? asInt(best['sku_id'])
          : (activeSkus.isEmpty ? 0 : asInt(activeSkus.first['id']));
    } else if (delta < 0 && rows.isNotEmpty) {
      final best = maxRow(rows)!;
      targetSku = asInt(best['sku_id']);
      targetWarehouse = asInt(best['warehouse_id']);
    } else {
      // 入库/零增减未指定：第一个规格（无规格为 0）的主仓库行，
      // 该行不存在时用该规格存量最大行，都没有则新建主仓库行。
      targetSku = activeSkus.isEmpty ? 0 : asInt(activeSkus.first['id']);
      final sameSku = rows.where((e) => asInt(e['sku_id']) == targetSku);
      final inMain = sameSku.where(
          (e) => asInt(e['warehouse_id']) == mainWarehouseId);
      if (inMain.isNotEmpty) {
        targetWarehouse = mainWarehouseId;
      } else {
        final best = maxRow(sameSku);
        targetWarehouse =
            best == null ? mainWarehouseId : asInt(best['warehouse_id']);
      }
    }
    if (targetSku != 0 && targetSpecName.isEmpty) {
      final s = await txn.query('product_skus',
          where: 'id=?', whereArgs: [targetSku], limit: 1);
      if (s.isNotEmpty) targetSpecName = asStr(s.first['name']);
    }
    if (targetSku == 0) targetSpecName = specName;
    var targetWarehouseName = '';
    if (targetWarehouse != 0) {
      final w = await txn.query('warehouses',
          where: 'id=?', whereArgs: [targetWarehouse], limit: 1);
      if (w.isNotEmpty) targetWarehouseName = asStr(w.first['name']);
    }
    // upsert 分仓行
    final exist = await txn.query('sku_stock',
        where: 'product_id=? AND sku_id=? AND warehouse_id=?',
        whereArgs: [productId, targetSku, targetWarehouse]);
    if (exist.isEmpty) {
      await txn.insert('sku_stock', {
        'product_id': productId,
        'sku_id': targetSku,
        'warehouse_id': targetWarehouse,
        'qty': delta,
      });
    } else {
      await txn.update(
          'sku_stock', {'qty': asDouble(exist.first['qty']) + delta},
          where: 'id=?', whereArgs: [asInt(exist.first['id'])]);
    }
    // 合计缓存以分仓合计为准（有规格=规格合计，无规格=原库存行）
    final sumRows = await txn.rawQuery(
        'SELECT COALESCE(SUM(qty),0) AS q FROM sku_stock WHERE product_id=?',
        [productId]);
    final after = asDouble(sumRows.first['q']);
    await txn.update('products', {'stock': after},
        where: 'id=?', whereArgs: [productId]);
    await txn.insert('stock_logs', {
      'product_id': productId,
      'product_name': name.isEmpty ? asStr(product['name']) : name,
      'delta': delta,
      'stock_after': after,
      'reason': reason,
      'date': dateMs,
      'ref': ref,
      'sku_id': targetSku == 0 ? null : targetSku,
      'spec_name': targetSpecName,
      'warehouse_id': targetWarehouse == 0 ? null : targetWarehouse,
      'warehouse_name': targetWarehouseName,
    });
    return (
      skuId: targetSku == 0 ? null : targetSku,
      specName: targetSpecName,
      warehouseId: targetWarehouse == 0 ? null : targetWarehouse,
      warehouseName: targetWarehouseName,
    );
  }

  // ---------- 统计 ----------
  /// 区间汇总：销售额/成本/毛利/进货额/退货/收款/付款/手工收支。
  /// 销售额/进货额为商品净额，不含运费（运费只进应收/欠款，另见 freight 键）；
  /// received/paidOut 按实际已收/已付（含订单 paid 与独立收付款记录，充值/预付也在内）。
  static Future<Map<String, int>> summary(int fromMs, int toMs) async {
    final os = await orders(fromMs: fromMs, toMs: toMs);
    var sales = 0, purchase = 0, saleRet = 0, purRet = 0;
    var received = 0, paidOut = 0;
    var freight = 0; // 销售单运费 - 销售退货运费（应收口径，不计入销售额）
    final ids = <int>[];
    for (final o in os) {
      final net = asInt(o['total_cents']) - asInt(o['discount_cents']);
      switch (o['kind']) {
        case OrderKind.sale:
          sales += net;
          freight += asInt(o['freight_cents']);
          received += asInt(o['paid_cents']);
          ids.add(asInt(o['id']));
          break;
        case OrderKind.purchase:
          purchase += net;
          paidOut += asInt(o['paid_cents']);
          break;
        case OrderKind.saleReturn:
          saleRet += net;
          freight -= asInt(o['freight_cents']);
          received -= asInt(o['paid_cents']); // 退货退款冲减实际收款
          break;
        case OrderKind.purchaseReturn:
          purRet += net;
          paidOut -= asInt(o['paid_cents']); // 进货退货退款冲减实际付款
          break;
      }
    }
    var cost = 0;
    if (ids.isNotEmpty) {
      final r = await raw(
          'SELECT COALESCE(SUM(qty*cost_cents),0) AS c FROM order_items WHERE order_id IN (${List.filled(ids.length, '?').join(',')})',
          ids);
      cost = asDouble(r.first['c']).round();
    }
    // 退货成本冲回
    final retIds = os
        .where((o) => o['kind'] == OrderKind.saleReturn)
        .map((o) => asInt(o['id']))
        .toList();
    if (retIds.isNotEmpty) {
      final r = await raw(
          'SELECT COALESCE(SUM(qty*cost_cents),0) AS c FROM order_items WHERE order_id IN (${List.filled(retIds.length, '?').join(',')})',
          retIds);
      cost -= asDouble(r.first['c']).round();
    }
    final pays = await q('payments',
        where: 'date>=? AND date<=? AND order_id IS NULL', whereArgs: [fromMs, toMs]);
    for (final p in pays) {
      if (p['kind'] == 'receive') received += asInt(p['amount_cents']);
      if (p['kind'] == 'pay') paidOut += asInt(p['amount_cents']);
    }
    final fin = await q('finance', where: 'date>=? AND date<=?', whereArgs: [fromMs, toMs]);
    var income = 0, expense = 0;
    for (final f in fin) {
      if (f['kind'] == 'income') income += asInt(f['amount_cents']);
      if (f['kind'] == 'expense') expense += asInt(f['amount_cents']);
    }
    final netSales = sales - saleRet;
    final gross = netSales - cost;
    return {
      'sales': sales,
      'saleReturn': saleRet,
      'netSales': netSales,
      'purchase': purchase,
      'purchaseReturn': purRet,
      'cost': cost,
      'gross': gross,
      'income': income,
      'expense': expense,
      'netProfit': gross + income - expense,
      'received': received,
      'paidOut': paidOut,
      'freight': freight,
    };
  }

  /// 全部应收/应付欠款合计。
  static Future<Map<String, int>> totalDebts() async {
    var recv = 0, pay = 0;
    for (final kind in ['customer', 'supplier']) {
      final ps = await q('partners', where: 'kind=?', whereArgs: [kind]);
      for (final p in ps) {
        final d = await partnerDebt(asInt(p['id']), kind);
        // 只合计正欠款，客户余额/供应商预付不抵消他人欠款
        if (d <= 0) continue;
        if (kind == 'customer') {
          recv += d;
        } else {
          pay += d;
        }
      }
    }
    return {'receivable': recv, 'payable': pay};
  }

  /// 库存成本总值（按进货成本档）。
  static Future<int> stockCostValue() async {
    final cid = await costLevelId();
    if (cid == null) return 0;
    final r = await raw(
        'SELECT COALESCE(SUM(p.stock*COALESCE(pp.price_cents,0)),0) AS v FROM products p LEFT JOIN product_prices pp ON pp.product_id=p.id AND pp.level_id=? WHERE p.deleted=0',
        [cid]);
    return asDouble(r.first['v']).round();
  }

  // ---------- 备份用全表导出/导入 ----------
  static Future<Map<String, List<Map<String, Object?>>>> dumpAll() async {
    final out = <String, List<Map<String, Object?>>>{};
    for (final t in tables) {
      out[t] = await q(t);
    }
    return out;
  }

  /// 覆盖恢复：事务内清空并写入（settings 中授权相关键由调用方先剔除/保留）。
  static Future<void> restoreAll(
      Map<String, List<Map<String, Object?>>> data) async {
    final d = await db;
    // 保留本机授权设置，备份不含授权、恢复不覆盖授权。
    // activation_used_codes（已用激活码指纹）必须保留，否则恢复旧
    // 备份就能洗掉已用记录、重复使用同一激活码续费。
    const authKeys = {
      'machine_code',
      'activation_seed',
      'activation_exp',
      'activation_iat',
      'activation_days',
      'activation_used_codes',
      'max_seen_time',
    };
    final keep = <String, String>{};
    for (final k in authKeys) {
      final v = await setting(k);
      if (v != null) keep[k] = v;
    }
    await d.transaction((txn) async {
      for (final t in tables.reversed) {
        await txn.delete(t);
      }
      for (final t in tables) {
        for (final row in data[t] ?? const []) {
          // 备份里即使混入授权键也一律忽略，只认本机保留的那份，
          // 防止改过的备份重置授权/已用激活码记录。
          if (t == 'settings' && authKeys.contains('${row['key']}')) {
            continue;
          }
          final r = Map<String, Object?>.from(row);
          // 旧备份兼容：v1 备份缺新列时补默认值（缺列本身也会走列默认值，
          // 这里显式补齐，null 也归一，避免恢复后出现 null 文本/运费）。
          if (t == 'products') {
            r['unit'] = asStr(r['unit']);
            r['spec'] = asStr(r['spec']);
            r['warehouse'] = asStr(r['warehouse']);
            // v4 前备份无 warehouse_id；0 归一为 null（未分仓）
            r['warehouse_id'] =
                r['warehouse_id'] == null || asInt(r['warehouse_id']) == 0
                    ? null
                    : asInt(r['warehouse_id']);
          }
          if (t == 'orders') {
            r['tag'] = asStr(r['tag']);
            r['freight_cents'] = asInt(r['freight_cents']);
            r['prepared'] = asInt(r['prepared']);
            r['shipped'] = asInt(r['shipped']);
            r['color_tag'] = asStr(r['color_tag']);
          }
          // v4 新表归一（旧备份无此三表，data 里为空，靠下方回填重建）
          if (t == 'warehouses') {
            r['name'] = asStr(r['name']);
            r['remark'] = asStr(r['remark']);
            r['sort'] = asInt(r['sort']);
          }
          if (t == 'product_skus') {
            r['name'] = asStr(r['name']);
            // price_cents 为 null 表示跟随价格档位，必须保留 null
            r['price_cents'] =
                r['price_cents'] == null ? null : asInt(r['price_cents']);
            r['sort'] = asInt(r['sort']);
            r['deleted'] = asInt(r['deleted']);
          }
          if (t == 'sku_stock') {
            r['sku_id'] = asInt(r['sku_id']);
            r['warehouse_id'] = asInt(r['warehouse_id']);
            r['qty'] = asDouble(r['qty']);
          }
          if (t == 'order_items' || t == 'stock_logs') {
            r['sku_id'] =
                r['sku_id'] == null ? null : asInt(r['sku_id']);
            r['spec_name'] = asStr(r['spec_name']);
            r['warehouse_id'] =
                r['warehouse_id'] == null ? null : asInt(r['warehouse_id']);
            r['warehouse_name'] = asStr(r['warehouse_name']);
          }
          if (t == 'order_items') {
            // v5 前备份无 is_gift，补 0；赠品行单价归一为 0 防金额复活。
            r['is_gift'] = asInt(r['is_gift']) == 0 ? 0 : 1;
            if (r['is_gift'] == 1) r['price_cents'] = 0;
          }
          await txn.insert(t, r,
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      // 旧备份（v4 前）没有 warehouses/product_skus/sku_stock：
      // 按旧单文本规格/仓库/库存回填新表，恢复后多规格/分仓口径一致。
      // 新备份的商品已有分仓行，回填自动跳过。
      await _backfillSkuWarehouse(txn);
      final wh = await txn.query('warehouses', limit: 1);
      if (wh.isEmpty) {
        await txn.insert('warehouses', {
          'name': '默认仓库',
          'remark': '',
          'sort': 0,
          'created_at': DateTime.now().millisecondsSinceEpoch,
        });
      }
      for (final e in keep.entries) {
        await txn.insert('settings', {'key': e.key, 'value': e.value},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }
}
