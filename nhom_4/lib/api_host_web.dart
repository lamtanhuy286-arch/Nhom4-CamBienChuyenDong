Future<Uri?> locateServer() async =>
    Uri(scheme: Uri.base.scheme, host: Uri.base.host, port: 8080);
