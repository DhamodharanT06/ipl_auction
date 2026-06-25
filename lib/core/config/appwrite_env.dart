class AppwriteEnv {
  static const endpoint = 'https://nyc.cloud.appwrite.io/v1';
  static const projectId = '69e70398003c632edda2';
  static const databaseId = 'ipl_auction_users';

  // Table IDs (max 10 chars - exact from Appwrite)
  static const usersCollectionId = 'users';
  static const roomsCollectionId = 'rooms';
  static const roomPlayersCollectionId = 'roomPlayers';
  static const auctionsCollectionId = 'auctions';
  static const bidsCollectionId = 'bids';
  static const playersCollectionId = 'players';
  static const squadsCollectionId = 'squads';

  static const bidFunctionId = '6a0ecde000091d9604b6';
  static const timerFunctionId = '66f84ada00007f1e7e3f';
}
