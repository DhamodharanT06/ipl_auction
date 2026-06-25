import 'dart:async';

import 'package:appwrite/appwrite.dart';
import 'package:ipl_auction_game/core/config/appwrite_env.dart';
import 'package:ipl_auction_game/models/room_model.dart';
import 'package:ipl_auction_game/models/room_player_model.dart';
import 'package:ipl_auction_game/services/database_service.dart';

class RealtimeService {
  RealtimeService(this._realtime, this._databases);

  final Realtime _realtime;
  final DatabaseService _databases;
  RealtimeSubscription? _roomSubscription;

  // ✅ FIX: Auto-reconnect + heartbeat poll for the room subscription.
  //
  // Root cause of "different devices show different data": the Appwrite
  // Flutter SDK does NOT automatically reconnect a realtime WebSocket once
  // it drops (this is a known SDK limitation, not unique to this app —
  // happens on screen lock, app backgrounding, or a brief network handover
  // between WiFi/cellular). When that happens, the device just stops
  // receiving updates forever and freezes on whatever it last received,
  // with no error shown to the user.
  //
  // Two layers of defense now:
  //   1. onDone/onError on the socket triggers an automatic resubscribe
  //      with a short backoff, so most drops self-heal within ~2 seconds.
  //   2. A periodic poll (every 4s) re-fetches the room document directly
  //      over HTTP regardless of socket state, and pushes it through the
  //      same stream. This guarantees the UI catches up even if the socket
  //      reconnect logic itself has a gap (e.g. silent half-open socket
  //      that never fires onDone/onError).
  Stream<RoomModel?> subscribeToRoom(String roomId) {
    _roomSubscription?.close();

    final controller = StreamController<RoomModel?>.broadcast();
    Timer? reconnectTimer;
    Timer? pollTimer;
    int reconnectAttempt = 0;
    bool disposed = false;

    void emitRoom(Map<String, dynamic> payload) {
      payload.putIfAbsent('\$id', () => roomId);
      if (!controller.isClosed) {
        controller.add(RoomModel.fromMap(payload));
      }
    }

    // Forward-declared so connect() and scheduleReconnect() can reference
    // each other; both are assigned before either is ever invoked.
    late void Function() connect;
    late void Function() scheduleReconnect;

    scheduleReconnect = () {
      reconnectTimer?.cancel();
      reconnectAttempt += 1;
      // Exponential backoff capped at 8s so a flaky network doesn't hammer
      // the server, but recovery still happens quickly in the common case.
      final delaySeconds = (1 << (reconnectAttempt.clamp(0, 3))).clamp(1, 8);
      reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
        if (!disposed) connect();
      });
    };

    connect = () {
      _roomSubscription?.close();

      _roomSubscription = _realtime.subscribe([
        'databases.${AppwriteEnv.databaseId}.collections.${AppwriteEnv.roomsCollectionId}.documents.$roomId',
      ]);

      _roomSubscription!.stream.listen(
        (event) {
          // Connection is alive and delivering events — reset backoff.
          reconnectAttempt = 0;

          if (event.events.any((e) => e.contains('.delete'))) {
            if (!controller.isClosed) controller.add(null);
            return;
          }
          final payload = Map<String, dynamic>.from(event.payload as Map);
          if (payload.isNotEmpty) {
            emitRoom(payload);
          }
        },
        onDone: () {
          if (!disposed) scheduleReconnect();
        },
        onError: (Object e) {
          if (!disposed) scheduleReconnect();
        },
      );
    };

    connect();

    // Heartbeat poll: re-fetch the room document over plain HTTP every 4s,
    // independent of the WebSocket's health. This is the hard safety net —
    // even if reconnect logic above has a gap, no device can stay stuck for
    // more than ~4 seconds.
    //
    // ⚠️ Important: DatabaseService.getRoom() returns null both when the
    // document genuinely doesn't exist AND when the HTTP call itself fails
    // (timeout, rate limit, brief connectivity drop) — it catches all
    // AppwriteExceptions the same way. We do NOT want a transient network
    // hiccup during a poll to be mistaken for "the host deleted the room"
    // and kick the player out. So the poll only forwards a null result
    // after it has happened consistently across a few consecutive polls —
    // a real deletion stays null on every subsequent poll, while a network
    // blip recovers on the next tick.
    int consecutiveNullPolls = 0;
    pollTimer = Timer.periodic(const Duration(seconds: 4), (_) async {
      try {
        final room = await _databases.getRoom(roomId);
        if (room == null) {
          consecutiveNullPolls += 1;
          // Require 3 consecutive null results (~12s) before treating this
          // as a real deletion, to ride out transient network failures.
          if (consecutiveNullPolls >= 3 && !controller.isClosed) {
            controller.add(null);
          }
          return;
        }
        consecutiveNullPolls = 0;
        if (!controller.isClosed) controller.add(room);
      } catch (_) {
        // Network hiccup on the poll itself — next tick will retry.
        // Deliberately does not touch consecutiveNullPolls here.
      }
    });

    controller.onCancel = () {
      disposed = true;
      reconnectTimer?.cancel();
      pollTimer?.cancel();
      _roomSubscription?.close();
    };

    return controller.stream;
  }

  // ✅ FIX: Added roomCode parameter (original bug).
  // Original filtered payload['roomId'] against the room's $id, but the
  // roomPlayers collection stores roomCode (e.g. "ABC123") in that field —
  // not the document $id. The filter always failed so nobody saw players update.
  //
  // ✅ FIX: Added auto-reconnect + heartbeat poll, same reasoning as
  // subscribeToRoom above — the realtime socket can silently die and never
  // recover on its own.
  Stream<List<RoomPlayerModel>> subscribeToRoomPlayers(
    String roomId,
    Future<List<RoomPlayerModel>> Function() loadPlayers, {
    String? roomCode,
  }) {
    final controller = StreamController<List<RoomPlayerModel>>.broadcast();
    RealtimeSubscription? subscription;
    Timer? reconnectTimer;
    Timer? pollTimer;
    int reconnectAttempt = 0;
    bool disposed = false;

    Future<void> emitPlayers() async {
      try {
        if (!controller.isClosed) {
          controller.add(await loadPlayers());
        }
      } catch (_) {
        // Next tick (realtime event or poll) will retry.
      }
    }

    late void Function() connect;
    late void Function() scheduleReconnect;

    scheduleReconnect = () {
      reconnectTimer?.cancel();
      reconnectAttempt += 1;
      final delaySeconds = (1 << (reconnectAttempt.clamp(0, 3))).clamp(1, 8);
      reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
        if (!disposed) connect();
      });
    };

    connect = () {
      subscription?.close();
      subscription = _realtime.subscribe([
        'databases.${AppwriteEnv.databaseId}.collections.${AppwriteEnv.roomPlayersCollectionId}.documents',
      ]);

      subscription!.stream.listen(
        (event) {
          reconnectAttempt = 0;
          final payload = Map<String, dynamic>.from(event.payload as Map);
          final eventRoomId = payload['roomId']?.toString();
          final matches = eventRoomId == roomId ||
              (roomCode != null && eventRoomId == roomCode);
          if (!matches) return;
          emitPlayers();
        },
        onDone: () {
          if (!disposed) scheduleReconnect();
        },
        onError: (Object e) {
          if (!disposed) scheduleReconnect();
        },
      );
    };

    connect();

    // Emit current state immediately on first subscribe
    emitPlayers();

    // Heartbeat poll: independent of socket health, re-fetch the player
    // list every 5s so the lobby/team-selection/auction screens can't get
    // permanently stuck even if the socket reconnect above has a gap.
    pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      emitPlayers();
    });

    controller.onCancel = () async {
      disposed = true;
      reconnectTimer?.cancel();
      pollTimer?.cancel();
      await subscription?.close();
    };

    return controller.stream;
  }

  // ✅ FIX: Added auto-reconnect + heartbeat poll, same reasoning as above.
  Stream<List<Map<String, dynamic>>> subscribeToBids(
    String roomId,
    Future<List<Map<String, dynamic>>> Function() loadBids,
  ) {
    final controller = StreamController<List<Map<String, dynamic>>>.broadcast();
    RealtimeSubscription? subscription;
    Timer? debounceTimer;
    Timer? reconnectTimer;
    Timer? pollTimer;
    int reconnectAttempt = 0;
    bool disposed = false;
    bool isLoading = false;

    Future<void> emitBids() async {
      if (isLoading) return;
      isLoading = true;
      try {
        final bidsList = await loadBids();
        if (!controller.isClosed) {
          controller.add(bidsList);
        }
      } catch (_) {
        // Next tick (realtime event or poll) will retry.
      } finally {
        isLoading = false;
      }
    }

    late void Function() connect;
    late void Function() scheduleReconnect;

    scheduleReconnect = () {
      reconnectTimer?.cancel();
      reconnectAttempt += 1;
      final delaySeconds = (1 << (reconnectAttempt.clamp(0, 3))).clamp(1, 8);
      reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
        if (!disposed) connect();
      });
    };

    connect = () {
      subscription?.close();
      subscription = _realtime.subscribe([
        'databases.${AppwriteEnv.databaseId}.collections.${AppwriteEnv.bidsCollectionId}.documents',
      ]);

      subscription!.stream.listen(
        (event) {
          reconnectAttempt = 0;
          debounceTimer?.cancel();
          debounceTimer = Timer(const Duration(milliseconds: 100), emitBids);
        },
        onDone: () {
          if (!disposed) scheduleReconnect();
        },
        onError: (Object e) {
          if (!disposed) scheduleReconnect();
        },
      );
    };

    connect();

    emitBids();

    // Heartbeat poll: catches up on missed bids even if the socket silently
    // dropped without firing onDone/onError.
    pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      emitBids();
    });

    controller.onCancel = () async {
      disposed = true;
      debounceTimer?.cancel();
      reconnectTimer?.cancel();
      pollTimer?.cancel();
      await subscription?.close();
    };

    return controller.stream;
  }

  Future<void> close() async {
    await _roomSubscription?.close();
    _roomSubscription = null;
  }

  void dispose() {
    _roomSubscription?.close();
    _roomSubscription = null;
  }
}