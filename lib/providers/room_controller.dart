import 'dart:async';

import 'package:appwrite/appwrite.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ipl_auction_game/core/constants/app_constants.dart';
import 'package:ipl_auction_game/models/room_model.dart';
import 'package:ipl_auction_game/providers/app_providers.dart';
import 'package:ipl_auction_game/providers/session_controller.dart';

class RoomController extends StateNotifier<AsyncValue<RoomModel?>> {
  RoomController(this._ref) : super(const AsyncData(null));

  final Ref _ref;
  StreamSubscription<RoomModel?>? _roomSub;

  Future<String?> createLobby({required int maxPlayers}) async {
    final session = _ref.read(sessionControllerProvider);
    if (session.uid == null || session.user == null) {
      return 'Complete signup before creating a lobby';
    }
    if (!await _hasActiveSession()) {
      return 'Session expired. Please sign in again.';
    }
    if (maxPlayers < 2) {
      return 'Select at least 2 players';
    }

    state = const AsyncLoading();
    try {
      final room = await _ref.read(databaseServiceProvider).createRoom(
            hostId: session.uid!,
            hostName: session.user!.username,
            maxPlayers: maxPlayers,
          );
      await _ref.read(cacheServiceProvider).cacheLastRoom(room.roomId);
      await watchRoom(room.roomId);
      return null;
    } catch (e, st) {
      state = AsyncError(e, st);
      return _friendlyLobbyError(e);
    }
  }

  Future<String?> joinLobby(String roomCode) async {
    final session = _ref.read(sessionControllerProvider);
    if (session.uid == null || session.user == null) {
      return 'Complete signup before joining a lobby';
    }
    if (!await _hasActiveSession()) {
      return 'Session expired. Please sign in again.';
    }

    state = const AsyncLoading();
    try {
      final db = _ref.read(databaseServiceProvider);
      final room = await db.getRoomByCode(roomCode);
      if (room == null) {
        throw Exception('Room not found');
      }

      final currentPlayers = await db.getRoomPlayers(room.roomId);
      if (currentPlayers.length >= room.maxPlayers) {
        throw Exception('Room is full');
      }

      await db.addRoomPlayer(
        roomId: room.roomId,
        userId: session.uid!,
        username: session.user!.username,
        hostId: room.hostId,
      );
      await _ref.read(cacheServiceProvider).cacheLastRoom(room.roomId);
      await watchRoom(room.roomId);
      return null;
    } catch (e, st) {
      state = AsyncError(e, st);
      return _friendlyLobbyError(e);
    }
  }

  Future<bool> _hasActiveSession() async {
    final account = await _ref.read(authServiceProvider).getCurrentUserOrNull();
    return account != null;
  }

  String _friendlyLobbyError(Object error) {
    if (error is AppwriteException) {
      final message = (error.message ?? '').toLowerCase();

      if (error.code == 401) {
        return 'Session expired. Please sign in again.';
      }

      if (kIsWeb &&
          (message.contains('origin') ||
              message.contains('platform') ||
              message.contains('cookie') ||
              message.contains('cors'))) {
        return 'Web platform is not fully configured in Appwrite. Add your Chrome debug URL to Appwrite Platforms and allow cookies.';
      }

      return error.message ?? error.toString();
    }
    return error.toString();
  }

  Future<void> watchRoom(String roomId) async {
    await _roomSub?.cancel();
    final db = _ref.read(databaseServiceProvider);
    final current = await db.getRoom(roomId);
    state = AsyncData(current);

    if (current == null) {
      return;
    }

    final stream = _ref.read(realtimeServiceProvider).subscribeToRoom(roomId);
    _roomSub = stream.listen((room) {
      state = AsyncData(room);
      if (room == null) {
        _roomSub?.cancel();
      }
    });
  }

  Future<void> assignTeams() async {
    final room = state.value;
    if (room == null) {
      return;
    }
    await _ref.read(databaseServiceProvider).assignTeamsRandomly(room);
  }

  Future<String?> startAuction(List<String>? playerIds) async {
    final room = state.value;
    if (room == null) {
      return 'Room unavailable';
    }

    final db = _ref.read(databaseServiceProvider);
    final players = await db.getRoomPlayers(room.roomId);

    final readyPlayers = players.where((player) => player.isReady).toList()
      ..sort((a, b) {
        final aJoined = a.joinedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bJoined = b.joinedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return aJoined.compareTo(bJoined);
      });

    final assignedPlayers = readyPlayers.where((player) => player.teamName != null && player.teamName!.isNotEmpty).toList();

    if (readyPlayers.isEmpty) {
      return 'No players have selected teams yet';
    }
    if (assignedPlayers.length != readyPlayers.length) {
      return 'All players must select a team before starting';
    }
    final uniqueTeams = assignedPlayers.map((player) => player.teamName!).toSet();
    if (uniqueTeams.length != readyPlayers.length) {
      return 'Each player must have a unique team';
    }

    final order = readyPlayers.map((player) => player.userId).toList();
    final firstPlayer = order.isNotEmpty ? order.first : null;

    try {
      await db.createAuction(
        roomId: room.roomId,
      );

      // ✅ FIX: Use updateRoomFields (partial update) instead of updateRoom()
      // which would overwrite the doc with only the 6 fields in toMap().
      await db.updateRoomFields(room.roomId, {
        'status': 'in_auction',
        'currentOrder': order,
        'currentPlayer': firstPlayer,
        'currentIplPlayerIndex': 0,
        'highestBid': 0,
        'highestBidder': null,
        'highestBidderName': null,
        'auctionPhase': 0,
        'timer': AppConstants.initialAuctionTimer,
      });
      return null;
    } catch (e, st) {
      print('Failed to start auction: $e');
      print(st);
      return e.toString();
    }
  }

  Future<String?> leaveRoom() async {
    final session = _ref.read(sessionControllerProvider);
    final room = state.value;
    if (session.uid == null || room == null) {
      return null;
    }

    try {
      final db = _ref.read(databaseServiceProvider);
      final players = await db.getRoomPlayers(room.roomId);
      final current = players.where((player) => player.userId == session.uid).toList();

      if (current.isNotEmpty) {
        final remaining = players.where((player) => player.userId != session.uid).toList()
          ..sort((a, b) {
            final aJoined = a.joinedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
            final bJoined = b.joinedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
            return aJoined.compareTo(bJoined);
          });

        if (room.hostId == session.uid && remaining.isNotEmpty) {
          final newHost = remaining.first;
          await db.transferHost(
            roomId: room.roomId,
            newHostId: newHost.userId,
            newHostName: newHost.username,
          );
        }

        await db.deleteRoomPlayer(roomId: room.roomId, userId: session.uid!);
      }

      await _roomSub?.cancel();
      state = const AsyncData(null);
      return null;
    } catch (e, st) {
      state = AsyncError(e, st);
      return e.toString();
    }
  }

  Future<String?> deleteRoom() async {
    final session = _ref.read(sessionControllerProvider);
    final room = state.value;
    if (session.uid == null || room == null) {
      return null;
    }
    if (room.hostId != session.uid) {
      return 'Only the host can delete the room';
    }

    try {
      final db = _ref.read(databaseServiceProvider);
      await db.deleteRoom(room.roomId);
      await _roomSub?.cancel();
      state = const AsyncData(null);
      return null;
    } catch (e, st) {
      state = AsyncError(e, st);
      return e.toString();
    }
  }

  Future<void> tickTimer() async {
    final room = state.value;
    if (room == null) {
      return;
    }
    final newTimer = (room.timer - 1).clamp(0, double.infinity).toInt();
    state = AsyncData(room.copyWith(timer: newTimer));
  }

  /// ✅ FIX: Places the bid by writing directly to the room document and the
  /// bids collection, instead of relying on the Appwrite Function (which may
  /// not be deployed / may silently fail). This guarantees the bid reaches
  /// every connected client through the room's realtime subscription.
  ///
  /// ✅ FIX: Added required playerName parameter — the IPL cricket player's
  /// name. Previously this used `room.currentPlayer` internally, which held
  /// a leftover bidder-rotation userId (from removed dead code), not the
  /// cricket player's name, and stopped updating after round one. Every bid
  /// recorded after that was tagged with the wrong player, so bid-history
  /// lookups for the summary screen could never find them.
  Future<String?> placeBid(int amount, {required String playerName}) async {
    final room = state.value;
    if (room == null) {
      return 'Room not found';
    }
    final session = _ref.read(sessionControllerProvider);
    if (session.uid == null || session.user == null) {
      return 'User not authenticated';
    }

    if (amount <= room.highestBid) {
      return 'Bid must be higher than ₹${room.highestBid}L';
    }

    try {
      final db = _ref.read(databaseServiceProvider);

      // 1) Update the room doc — this is what every client listens to.
      await db.updateRoomFields(room.roomId, {
        'highestBid': amount,
        'highestBidder': session.uid,
        'highestBidderName': session.user!.username,
        'timer': AppConstants.initialAuctionTimer,
        'auctionPhase': 0,
      });

      // 2) Record the bid in the bids collection (for bid history / audit).
      //
      // ✅ FIX: Uses auction.roomId (the room code, e.g. "AB12CD" — always
      // ≤10 chars) instead of auction.id (the full Appwrite document ID,
      // which can be up to 36 chars). The `bids` collection's `auctionId`
      // column is constrained to Size: 10, so every previous write here was
      // being rejected by Appwrite's own validation, 100% of the time,
      // silently swallowed by the catch block below. auction.roomId is
      // already unique for the lifetime of one auction (one active auction
      // per room), so this is a safe substitute requiring no schema change.
      try {
        final auction = await db.getAuctionForRoom(room.roomId);
        if (auction != null) {
          await db.placeBid(
            auctionId: auction.roomId,
            userId: session.uid!,
            username: session.user!.username,
            bidAmount: amount,
            playerName: playerName,
          );
        }
      } on AppwriteException catch (e) {
        // ⚠️ IMPORTANT: This is intentionally non-fatal so a transient
        // network blip never blocks the live bid (the room document update
        // above already succeeded, which is what every device actually
        // displays). BUT: if this is consistently throwing a 400-type
        // validation error (not a network timeout), it usually means a
        // collection attribute is too small for the data being written —
        // e.g. a "Size: 10" string column can't hold a real ~20-36 char
        // Appwrite document/user ID. That kind of error will repeat on
        // EVERY bid forever, silently breaking bid history, "My Bought
        // Players", and the post-auction summary (sold players can show up
        // as "unsold" because no matching bid record can ever be found).
        // Logged loudly here specifically so it's not missed.
        print('⚠️ Failed to record bid history (AppwriteException, code ${e.code}): ${e.message}');
        if (e.code == 400) {
          print('🔎 This looks like a schema/validation error, not a network issue.');
          print('🔎 Check that bids.auctionId and bids.userId are sized large enough');
          print('🔎 for real Appwrite IDs (up to 36 chars) — a "Size: 10" string column');
          print('🔎 will reject every single bid write with this exact error, every time.');
        }
      } catch (e) {
        print('⚠️ Failed to record bid history (non-Appwrite error): $e');
      }

      // 3) Optimistic local update so the bidder's own UI updates instantly.
      state = AsyncData(room.copyWith(
        highestBid: amount,
        highestBidder: session.uid,
        highestBidderName: session.user!.username,
        timer: AppConstants.initialAuctionTimer,
        auctionPhaseInt: 0,
      ));
      return null;
    } catch (e, st) {
      print('❌ Error placing bid: $e');
      print(st);
      return e.toString();
    }
  }

  /// ✅ FIX: Guarded so only the host can advance the auction.
  /// ✅ FIX: Clears highestBid/highestBidder/highestBidderName and resets
  /// auctionPhase so the next player's round doesn't show stale data.
  /// ✅ FIX: Increments currentIplPlayerIndex so every client's player card
  /// advances together (previously only the host's local _currentIndex moved).
  /// ✅ FIX: Removed the currentOrder/currentPlayer bidder-rotation logic
  /// that used to run here. Those fields were written to the room document
  /// on every single call but never read anywhere in the UI — they were
  /// leftover from an earlier design. Keeping them required an extra
  /// getRoomPlayers() network round-trip on every Sold/Unsold press, adding
  /// unnecessary latency for no visible effect. currentIplPlayerIndex (the
  /// field that actually drives which player card is shown) is unaffected
  /// by this cleanup — it always incremented independently.
  Future<void> nextPlayer({required bool sold}) async {
    // ✅ FIX: This used to call `_ref.read(isHostProvider)`, but
    // isHostProvider's body does `ref.watch(roomControllerProvider)` —
    // and nextPlayer() is a method running ON the RoomController notifier
    // that backs roomControllerProvider. Reading that provider's value from
    // inside a method already executing on its own notifier is a
    // same-tick, self-referential read. Riverpod's dependency tracker
    // correctly (if confusingly) flags this as CircularDependencyError, even
    // though there's no actual infinite loop — just illegal re-entrancy.
    //
    // This was silently breaking EVERY single call to nextPlayer() on every
    // device: the exception was caught in auction_screen.dart's try/catch
    // around this call, which only advanced the HOST's local _currentIndex
    // and never reached the code below that writes to the database. That
    // is the real reason "all devices show different players" came back —
    // the previous ordering fix was correct, but the index itself was never
    // being broadcast to other devices at all, because this function was
    // throwing before it could do anything.
    //
    // Fixed by checking host status directly from already-available local
    // state instead of routing through isHostProvider.
    final room = state.value;
    if (room == null) {
      return;
    }
    final session = _ref.read(sessionControllerProvider);
    final isHost = session.uid != null && session.uid == room.hostId;
    if (!isHost) return;

    final db = _ref.read(databaseServiceProvider);

    // Deduct budget from the winner before clearing highestBid/highestBidder.
    if (sold && room.highestBid > 0 && room.highestBidder != null) {
      try {
        await db.deductBudget(
          roomId: room.roomId,
          userId: room.highestBidder!,
          amount: room.highestBid,
        );
      } catch (e) {
        print('⚠️ Failed to deduct budget: $e');
      }
    }

    final nextIplIndex = room.currentIplPlayerIndex + 1;

    final fieldsToUpdate = <String, dynamic>{
      'currentIplPlayerIndex': nextIplIndex,
      'highestBid': 0,
      'highestBidder': null,
      'highestBidderName': null,
      'auctionPhase': 0,
      'timer': AppConstants.initialAuctionTimer,
    };

    try {
      await db.updateRoomFields(room.roomId, fieldsToUpdate);
    } catch (e) {
      // ✅ FIX: Previously this failure was silently swallowed and local
      // state still advanced below regardless, meaning the host's screen
      // could move on even when the database write failed — leaving every
      // other device permanently out of sync with no way to recover except
      // the realtime heartbeat poll catching up later. Now it's logged so
      // it's at least visible in debug, and local state still advances
      // (the host must be able to keep playing even on a flaky connection;
      // the heartbeat poll/reconnect logic in RealtimeService is what
      // reconciles other devices afterward).
      print('⚠️ Failed to persist nextPlayer to database: $e');
    }

    state = AsyncData(room.copyWith(
      currentIplPlayerIndex: nextIplIndex,
      highestBid: 0,
      highestBidder: null,
      highestBidderName: null,
      auctionPhaseInt: 0,
      timer: AppConstants.initialAuctionTimer,
    ));
  }

  Future<void> approve(String uid, bool approved) async {
    final room = state.value;
    if (room == null) {
      return;
    }
    await _ref.read(databaseServiceProvider).updateRoomPlayer(
      roomId: room.roomId,
      userId: uid,
      isReady: approved,
    );
  }

  /// ✅ FIX: Uses updateRoomFields for the status-only change so other
  /// auction-state fields aren't clobbered by RoomModel.toMap().
  Future<void> updateRoomStatus(RoomStatus status) async {
    final room = state.value;
    if (room == null) {
      return;
    }
    final statusString = status == RoomStatus.inAuction
        ? 'in_auction'
        : status == RoomStatus.completed
            ? 'completed'
            : 'waiting';
    await _ref.read(databaseServiceProvider).updateRoomFields(
      room.roomId,
      {'status': statusString},
    );
    state = AsyncData(room.copyWith(status: status));
  }

  Future<void> updatePlayerReady(String userId, bool isReady) async {
    final room = state.value;
    if (room == null) {
      return;
    }
    await _ref.read(databaseServiceProvider).updateRoomPlayer(
      roomId: room.roomId,
      userId: userId,
      isReady: isReady,
    );
  }

  @override
  void dispose() {
    _roomSub?.cancel();
    super.dispose();
  }
}

final roomControllerProvider =
    StateNotifierProvider<RoomController, AsyncValue<RoomModel?>>((ref) {
  return RoomController(ref);
});

final isHostProvider = Provider<bool>((ref) {
  final room = ref.watch(roomControllerProvider).value;
  final uid = ref.watch(sessionControllerProvider.select((s) => s.uid));
  return room != null && uid != null && room.hostId == uid;
});