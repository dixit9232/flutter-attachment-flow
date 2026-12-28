import 'package:dio/dio.dart';

HttpClientAdapter createBrowserAdapter({
  required int maxResponseBytes,
  required Duration timeout,
  required bool allowLoopbackHttp,
}) => throw UnsupportedError('Browser transport unavailable');
