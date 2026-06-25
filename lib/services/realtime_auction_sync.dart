/// Realtime Synchronization Helper
/// This provides utilities to synchronize auction state across all connected clients
/// 
/// Key responsibilities:
/// - Listen to room update events
/// - Sync timer with server
/// - Display phase status to all players
/// - Mark players as sold/unsold correctly

import 'package:ipl_auction_game/models/room_model.dart';

class RealtimeAuctionSync {
  RealtimeAuctionSync();

  /// Parse auction phase from room state
  static AuctionPhase parsePhase(RoomModel room) {
    final phaseInt = room.auctionState is int ? room.auctionState as int : 0;
    final phaseStr = room.auctionState is String ? (room.auctionState as String).toUpperCase() : '';

    if (phaseInt == 3 || phaseStr.contains('SOLD') || phaseStr.contains('UNSOLD')) {
      return room.highestBid == 0 ? AuctionPhase.unsold : AuctionPhase.sold;
    } else if (phaseInt == 2 || phaseStr.contains('TWICE')) {
      return AuctionPhase.goingTwice;
    } else if (phaseInt == 1 || phaseStr.contains('ONCE')) {
      return AuctionPhase.goingOnce;
    }
    return AuctionPhase.bidding;
  }

  /// Get display text for auction phase
  static String getPhaseDisplayText(AuctionPhase phase, int highestBid) {
    switch (phase) {
      case AuctionPhase.bidding:
        return 'Place your bids';
      case AuctionPhase.goingOnce:
        return 'Going Once!';
      case AuctionPhase.goingTwice:
        return 'Going Twice!';
      case AuctionPhase.sold:
        return 'SOLD!';
      case AuctionPhase.unsold:
        return 'UNSOLD';
    }
  }

  /// Determine if a player is unsold based on highest bid
  static bool isPlayerUnsold(int highestBid) => highestBid == 0;

  /// Determine if player can bid based on current state
  static bool canPlayerBid(
    int currentBid,
    int playerBudget,
    String currentBidderName,
    String playerName,
    AuctionPhase phase,
  ) {
    // Cannot bid during "Going Once" or "Going Twice" phases
    if (phase == AuctionPhase.goingOnce || 
        phase == AuctionPhase.goingTwice || 
        phase == AuctionPhase.sold ||
        phase == AuctionPhase.unsold) {
      return false;
    }

    // Cannot bid if you're already the highest bidder
    if (playerName == currentBidderName) {
      return false;
    }

    // Must have budget for next bid
    return playerBudget > currentBid;
  }

  /// Get next bid increment for UI suggestions
  static int getNextBidIncrement(int currentBid) {
    if (currentBid == 0) return 20; // First bid
    if (currentBid < 50) return 10;
    if (currentBid < 100) return 20;
    if (currentBid < 250) return 50;
    if (currentBid < 500) return 100;
    return 250;
  }

  /// Get suggested bid amounts for quick bid buttons
  static List<int> getSuggestedBids(int currentBid) {
    final increment = getNextBidIncrement(currentBid);
    final nextBid = currentBid == 0 ? 20 : currentBid + increment;
    return [
      nextBid,
      nextBid + increment,
      nextBid + (increment * 2),
    ];
  }
}

/// Auction phase enumeration
/// Used to standardize phase representation across the app
enum AuctionPhase {
  bidding,      // 0: Normal bidding phase - bids allowed
  goingOnce,    // 1: First call - no new bids
  goingTwice,   // 2: Second call - no new bids
  sold,         // 3: Player sold to highest bidder
  unsold,       // 3: Player went unsold (no bids)
}
