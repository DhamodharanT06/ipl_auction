import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:ipl_auction_game/core/config/sheets_env.dart';
import 'package:ipl_auction_game/models/player_model.dart';
import 'package:ipl_auction_game/services/cache_service.dart';
import 'package:ipl_auction_game/services/database_service.dart';
import 'package:ipl_auction_game/services/sheets_service.dart';

class PlayerSheetService {
  PlayerSheetService(this._cacheService);

  final CacheService _cacheService;

  // ✅ FIX: Root cause of "all devices showing different players" even
  // after the currentIplPlayerIndex sync fix. Every device independently
  // fetches this list from a Google Sheets CSV export, and that export's
  // row order is NOT guaranteed to be identical across separate requests
  // (sheet-side caching, CDN edge differences, or any view/filter on the
  // sheet can all affect it). So device A's players[5] could genuinely be
  // a different cricket player than device B's players[5], even though
  // both devices correctly agree on the index itself via the room's
  // currentIplPlayerIndex field — the index was in sync, but what it
  // pointed to wasn't.
  //
  // Fixed by sorting deterministically immediately after fetching, on
  // every device, every time: highest base price first (marquee players
  // auctioned first, matching real IPL auction convention), with player
  // name as a tie-breaker for players sharing the same base price (so two
  // ₹200L players always land in the same relative order on every device,
  // not whatever order the sheet happened to return them in that request).
  List<PlayerModel> _withStableOrder(List<PlayerModel> players) {
    final sorted = [...players];
    sorted.sort((a, b) {
      final priceCompare = b.basePrice.compareTo(a.basePrice);
      if (priceCompare != 0) return priceCompare;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return sorted;
  }

  Future<List<PlayerModel>> loadPlayers({bool refresh = true}) async {
    final cached = _cacheService.readPlayers().map(PlayerModel.fromMap).toList();
    if (!refresh) {
      return _withStableOrder(cached);
    }

    try {
      final response = await http.get(Uri.parse(SheetsEnv.appsScriptEndpoint));
      if (response.statusCode != 200) {
        // Fallback to CSV export if apps script not available
        return _withStableOrder(await fetchPlayersFromSheet(SheetsEnv.csvExportUrl));
      }

      final body = jsonDecode(response.body);
      final list = (body is List ? body : body['players'] as List?) ?? [];
      final maps = list
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final players = maps.map(PlayerModel.fromMap).toList();
      await _cacheService.cachePlayers(maps);
      return _withStableOrder(players);
    } catch (_) {
      // Try CSV fallback when Apps Script call fails
      try {
        return _withStableOrder(await fetchPlayersFromSheet(SheetsEnv.csvExportUrl));
      } catch (_) {
        return _withStableOrder(cached);
      }
    }
  }

  /// Fetch players from the sheet (using CSV fallback) and create/update
  /// each player in the Appwrite `players` collection via [db].
  Future<int> importPlayersToDb(DatabaseService db, {bool refresh = true}) async {
    final players = await loadPlayers(refresh: refresh);
    var imported = 0;
    for (final p in players) {
      try {
        await db.createOrUpdatePlayer(p);
        imported += 1;
      } catch (_) {
        // ignore single row failures but continue importing
      }
    }
    return imported;
  }
}