import 'package:appwrite/appwrite.dart';
import 'package:ipl_auction_game/core/config/appwrite_env.dart';

class AppwriteClientService {
  AppwriteClientService() {
    client
      ..setEndpoint(AppwriteEnv.endpoint)
      ..setProject(AppwriteEnv.projectId);
    // ✅ FIX: Removed setSelfSigned(true) — it disables SSL verification and
    // causes Play Store rejection. Cloud Appwrite has a valid cert; not needed.

    account = Account(client);
    databases = Databases(client);
    functions = Functions(client);
    realtime = Realtime(client);
  }

  final Client client = Client();
  late final Account account;
  late final Databases databases;
  late final Functions functions;
  late final Realtime realtime;
}