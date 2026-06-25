/// Realtime Sync Bridge
/// 
/// Bridges between the DUMMY GameProvider and actual Appwrite realtime updates.
/// This allows the auction to work with server-driven synchronization without
/// completely rewriting GameProvider.

import 'package:ipl_auction_game/models/game_models.dart';

class RealtimeSyncBridge {
  /// Update GameProvider's AuctionState with server values
  static AuctionState syncAuctionWithServer(
    AuctionState current, {
    required int serverCurrentBid,
    required String serverCurrentBidder,
    required String serverCurrentBidderTeam,
    required int serverCountdownPhase,
  }) {
    return AuctionState(
      id: current.id,
      roomId: current.roomId,
      players: current.players,
      currentPlayerIndex: current.currentPlayerIndex,
      currentBid: serverCurrentBid,
      currentBidder: serverCurrentBidder,
      currentBidderTeam: serverCurrentBidderTeam,
      status: current.status,
      countdownPhase: serverCountdownPhase,
      startedAt: current.startedAt,
    );
  }

  /// Validate if a bid amount is acceptable
  /// Returns error message if invalid, null if valid
  static String? validateBid(
    int bidAmount,
    int currentBid,
    int playerBudget,
    String currentBidder,
    String playerName,
  ) {
    if (bidAmount <= currentBid) {
      return 'Bid must be higher than ₹${currentBid}L';
    }

    if (bidAmount > playerBudget) {
      return 'Insufficient budget. You have ₹${playerBudget}L';
    }

    if (playerName == currentBidder) {
      return 'You are already the highest bidder';
    }

    return null; // Valid bid
  }

  /// Calculate next suggested bid amounts
  static List<int> getNextBidSuggestions(int currentBid) {
    int getIncrement(int bid) {
      if (bid == 0) return 10;
      if (bid < 50) return 10;
      if (bid < 100) return 20;
      if (bid < 250) return 50;
      if (bid < 500) return 100;
      return 250;
    }

    final increment = getIncrement(currentBid);
    final nextBid = currentBid == 0 ? 20 : currentBid + increment;

    return [
      nextBid,
      nextBid + increment,
      nextBid + (increment * 2),
    ];
  }

  /// Check if player can bid based on current phase
  /// Phase: 0=normal bidding, 1=going once, 2=going twice, 3=sold
  static bool canBidInPhase(int countdownPhase) {
    // Only allow bidding in normal bidding phase (0)
    return countdownPhase == 0;
  }

  /// Get phase display text
  static String getPhaseDisplayText(int phase, int highestBid) {
    switch (phase) {
      case 0:
        return 'Place your bids';
      case 1:
        return 'Going Once!';
      case 2:
        return 'Going Twice!';
      case 3:
        return highestBid == 0 ? 'UNSOLD' : 'SOLD!';
      default:
        return '';
    }
  }

  /// Determine unsold status
  static bool isUnsold(int highestBid) => highestBid == 0;
}
