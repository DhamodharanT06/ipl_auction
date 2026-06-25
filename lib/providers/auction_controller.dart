import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ipl_auction_game/models/room_model.dart';
import 'package:ipl_auction_game/providers/app_providers.dart';
import 'package:ipl_auction_game/providers/room_controller.dart';
import 'package:ipl_auction_game/providers/session_controller.dart';

/// Auction Controller using Riverpod
///
/// Manages all auction state and synchronization with server.
/// Key responsibilities:
/// - Listen to room state updates (timer, bids, current player)
/// - Determine auction phase (BIDDING, GOING_ONCE, GOING_TWICE, SOLD/UNSOLD)
/// - Track which players are unsold vs sold
///
/// ✅ FIX: Removed the Timer.periodic that called the timer Appwrite Function
/// every second per user. With 8 players that was 480 function executions a
/// minute — enough to exhaust the free tier in minutes and cause race
/// conditions from out-of-order responses. The timer is now purely local on
/// the host (see AuctionScreen) and broadcast to Appwrite only on phase
/// transitions; non-hosts read it from the room's realtime stream.
class AuctionController extends StateNotifier<AsyncValue<AuctionState?>> {
  AuctionController(this._ref) : super(const AsyncData(null));

  final Ref _ref;
  StreamSubscription<RoomModel?>? _roomSub;

  /// Initialize the auction state for a room
  Future<void> watchAuction(String roomId) async {
    await _roomSub?.cancel();

    final db = _ref.read(databaseServiceProvider);
    final rt = _ref.read(realtimeServiceProvider);

    try {
      final room = await db.getRoom(roomId);
      if (room != null) {
        state = AsyncData(AuctionState.fromRoom(room));
      }

      final stream = rt.subscribeToRoom(roomId);
      _roomSub = stream.listen((updatedRoom) {
        if (updatedRoom != null) {
          state = AsyncData(AuctionState.fromRoom(updatedRoom));
        }
      });
    } catch (e, st) {
      print('❌ Error watching auction: $e');
      print(st);
      state = AsyncError(e, st);
    }
  }

  /// Place a bid (called by UI). Delegates to RoomController.placeBid which
  /// writes directly to the room document — see room_controller.dart.
  Future<String?> placeBid(int bidAmount) async {
    final currentState = state.value;
    if (currentState == null) {
      return 'Auction not initialized';
    }

    final session = _ref.read(sessionControllerProvider);
    if (session.uid == null || session.user == null) {
      return 'User not authenticated';
    }

    return _ref.read(roomControllerProvider.notifier).placeBid(bidAmount);
  }

  /// Get next bid amount for UI buttons
  int getNextBidAmount() {
    final currentState = state.value;
    if (currentState == null) return 20;

    final currentBid = currentState.highestBid;
    if (currentBid == 0) return 20;

    if (currentBid < 50) return currentBid + 10;
    if (currentBid < 100) return currentBid + 20;
    if (currentBid < 250) return currentBid + 50;
    if (currentBid < 500) return currentBid + 100;
    return currentBid + 250;
  }

  /// Determine the phase text to display
  String getPhaseText() {
    final currentState = state.value;
    if (currentState == null) return '';

    switch (currentState.auctionPhase) {
      case 0:
        return 'Place your bids';
      case 1:
        return 'Going Once!';
      case 2:
        return 'Going Twice!';
      case 3:
        return currentState.highestBid == 0 ? 'UNSOLD' : 'SOLD!';
      default:
        return '';
    }
  }

  @override
  void dispose() {
    _roomSub?.cancel();
    super.dispose();
  }
}

/// Riverpod Provider for AuctionController
final auctionControllerProvider =
    StateNotifierProvider.autoDispose<AuctionController, AsyncValue<AuctionState?>>((ref) {
  return AuctionController(ref);
});

/// Auction state model matching server fields
class AuctionState {
  const AuctionState({
    required this.roomId,
    required this.auctionId,
    required this.currentPlayer,
    required this.highestBid,
    required this.highestBidder,
    required this.highestBidderName,
    required this.timer,
    required this.auctionPhase,
  });

  final String roomId;
  final String auctionId;
  final String currentPlayer;
  final int highestBid;
  final String? highestBidder;
  final String? highestBidderName;
  final int timer;
  final int auctionPhase; // 0=BIDDING, 1=GOING_ONCE, 2=GOING_TWICE, 3=SOLD/UNSOLD

  /// Create from RoomModel
  /// ✅ FIX: highestBidder/highestBidderName now read from the room's own
  /// fields (set by RoomController.placeBid) instead of incorrectly mapping
  /// to room.hostId/room.hostName.
  factory AuctionState.fromRoom(RoomModel room) {
    return AuctionState(
      roomId: room.roomId,
      auctionId: room.roomId,
      currentPlayer: room.currentPlayer ?? 'Unknown',
      highestBid: room.highestBid,
      highestBidder: room.highestBidder,
      highestBidderName: room.highestBidderName,
      timer: room.timer,
      auctionPhase: room.auctionPhaseInt,
    );
  }

  bool get isUnsold => highestBid == 0;

  AuctionState copyWith({
    String? roomId,
    String? auctionId,
    String? currentPlayer,
    int? highestBid,
    String? highestBidder,
    String? highestBidderName,
    int? timer,
    int? auctionPhase,
  }) {
    return AuctionState(
      roomId: roomId ?? this.roomId,
      auctionId: auctionId ?? this.auctionId,
      currentPlayer: currentPlayer ?? this.currentPlayer,
      highestBid: highestBid ?? this.highestBid,
      highestBidder: highestBidder ?? this.highestBidder,
      highestBidderName: highestBidderName ?? this.highestBidderName,
      timer: timer ?? this.timer,
      auctionPhase: auctionPhase ?? this.auctionPhase,
    );
  }
}