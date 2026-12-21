import 'dart:async';

import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/file_library/application/local_cloud_copies.dart';
import 'package:appflowy/plugins/import_page/file_upload_service.dart';
import 'package:appflowy/shared/af_user_profile_extension.dart';
import 'package:appflowy/shared/custom_image_cache_manager.dart';
import 'package:appflowy/util/diagnostic_build.dart';
import 'package:appflowy/util/string_extension.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra/uuid.dart';
import 'package:flowy_infra_ui/style_widget/text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:string_validator/string_validator.dart';

/// This widget handles the downloading and caching of either internal or network images.
/// It will append the access token to the URL if the URL is internal.
class FlowyNetworkImage extends StatefulWidget {
  const FlowyNetworkImage({
    super.key,
    this.userProfilePB,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.progressIndicatorBuilder,
    this.errorWidgetBuilder,
    required this.url,
    this.maxRetries = 5,
    this.retryDuration = const Duration(seconds: 6),
    this.retryErrorCodes = const {404},
    this.onImageLoaded,
  });

  /// The URL of the image.
  final String url;

  /// The width of the image.
  final double? width;

  /// The height of the image.
  final double? height;

  /// The fit of the image.
  final BoxFit fit;

  /// The user profile.
  ///
  /// If the userProfilePB is not null, the image will be downloaded with the access token.
  final UserProfilePB? userProfilePB;

  /// The progress indicator builder.
  final ProgressIndicatorBuilder? progressIndicatorBuilder;

  /// The error widget builder.
  final LoadingErrorWidgetBuilder? errorWidgetBuilder;

  /// Retry loading the image if it fails.
  final int maxRetries;

  /// Retry duration
  final Duration retryDuration;

  /// Retry error codes.
  final Set<int> retryErrorCodes;

  final void Function(bool isImageInCache)? onImageLoaded;

  @override
  FlowyNetworkImageState createState() => FlowyNetworkImageState();
}

class FlowyNetworkImageState extends State<FlowyNetworkImage> {
  CustomImageCacheManager get manager => CustomImageCacheManager();
  final retryCounter = FlowyNetworkRetryCounter();

  // This is used to clear the retry count when the widget is disposed in case of the url is the same.
  String? retryTag;
  late String traceId;
  FileImage? _localImage;
  int _imageLookup = 0;
  bool _findingLocalImage = false;
  String? _overrideAuthorizationAccessToken;
  bool _didRetryAfterTokenRefresh = false;
  bool _isRefreshingAuthorizationToken = false;

  @override
  void initState() {
    super.initState();
    _startImage();
  }

  @override
  void didUpdateWidget(covariant FlowyNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.userProfilePB?.id != widget.userProfilePB?.id) {
      if (retryTag case final tag?) {
        retryCounter.clear(
          tag: tag,
          url: oldWidget.url,
          maxRetries: oldWidget.maxRetries,
        );
      }
      _overrideAuthorizationAccessToken = null;
      _didRetryAfterTokenRefresh = false;
      _isRefreshingAuthorizationToken = false;
      _startImage();
    }
  }

  void _startImage() {
    assert(isURL(widget.url));
    traceId = ponyNotesDiagTraceId('image', widget.url);
    retryTag = retryCounter.add(widget.url);
    final authorizationToken = widget.userProfilePB?.authorizationAccessToken;
    _logImageEvent(
      'init',
      {
        'requestUrl': diagnosticRedactedUrl(widget.url),
        'hasUserProfile': widget.userProfilePB != null,
        'hasToken': widget.userProfilePB?.token.isNotEmpty ?? false,
        'tokenLength': widget.userProfilePB?.token.length,
        'hasAuthorizationToken': authorizationToken?.isNotEmpty ?? false,
        'authorizationTokenLength': authorizationToken?.length,
        'tokenSource':
            widget.userProfilePB?.authorizationAccessTokenSource ?? 'none',
        'isAppFlowyCloudUrl': widget.url.isAppFlowyCloudUrl,
      },
    );

    final generation = ++_imageLookup;
    final uri = Uri.tryParse(widget.url);
    _localImage = null;
    if (uri != null && LocalCloudCopies.isCloudObject(uri)) {
      _findingLocalImage = true;
      unawaited(_loadLocalImage(uri, generation));
    } else {
      _findingLocalImage = false;
      _checkImageCache(generation);
    }
  }

  Future<void> _loadLocalImage(Uri uri, int generation) async {
    final file = await LocalCloudCopies.find(uri);
    if (!mounted || generation != _imageLookup) return;
    final image = file == null ? null : FileImage(file);
    // The same export path may previously have held a different image.
    if (image != null) await image.evict();
    if (!mounted || generation != _imageLookup) return;
    setState(() {
      _localImage = image;
      _findingLocalImage = false;
    });
    if (image != null) {
      widget.onImageLoaded?.call(true);
    } else {
      _checkImageCache(generation);
    }
  }

  void _checkImageCache(int generation) {
    final url = widget.url;
    manager.getFileFromCache(url).then((file) {
      if (!mounted || generation != _imageLookup) return;
      final cacheHit =
          file != null && file.file.path.isNotEmpty && file.originalUrl == url;
      _logImageEvent(
        'cache_checked',
        {
          'cacheHit': cacheHit,
          'cachePathPresent': file?.file.path.isNotEmpty,
        },
      );
      widget.onImageLoaded?.call(
        cacheHit,
      );
    });
  }

  @override
  void reassemble() {
    super.reassemble();

    if (retryTag != null) {
      retryCounter.clear(
        tag: retryTag!,
        url: widget.url,
        maxRetries: widget.maxRetries,
      );
    }
  }

  @override
  void dispose() {
    if (retryTag != null) {
      retryCounter.clear(
        tag: retryTag!,
        url: widget.url,
        maxRetries: widget.maxRetries,
      );
    }

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_findingLocalImage) {
      return SizedBox(width: widget.width, height: widget.height);
    }
    if (_localImage case final image?) {
      return Image(
        image: image,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        errorBuilder: (_, __, ___) => _buildNetworkImage(),
      );
    }
    return _buildNetworkImage();
  }

  Widget _buildNetworkImage() {
    if (widget.url.isAppFlowyCloudUrl) {
      assert(
        widget.userProfilePB != null && widget.userProfilePB!.token.isNotEmpty,
      );
    }
    return ListenableBuilder(
      listenable: retryCounter,
      builder: (context, child) {
        final url = widget.url;
        final generation = _imageLookup;
        final retryCount = retryCounter.getRetryCount(url);
        final headers = _buildRequestHeader();
        _logImageEvent(
          'build',
          {
            'requestUrl': diagnosticRedactedUrl(widget.url),
            'retryCount': retryCount,
            'hasAuthorization': headers.containsKey('Authorization'),
          },
        );
        return CachedNetworkImage(
          key: ValueKey('${widget.url}_$retryCount'),
          cacheManager: manager,
          httpHeaders: headers,
          imageUrl: widget.url,
          fit: widget.fit,
          width: widget.width,
          height: widget.height,
          progressIndicatorBuilder: widget.progressIndicatorBuilder,
          errorWidget: _errorWidgetBuilder,
          errorListener: (value) async {
            if (!mounted || generation != _imageLookup) return;
            _logImageEvent(
              'load_error',
              {
                ...diagnosticImageErrorFields(
                  widget.url,
                  source: 'CachedNetworkImage.errorListener',
                  error: value,
                ),
                'retryCount': retryCount,
              },
              error: value,
            );

            // clear the cache and retry
            await manager.removeFile(url);
            if (!mounted || generation != _imageLookup) return;
            final didRefreshToken = await _retryAfterTokenRefresh(value);
            if (mounted && generation == _imageLookup && !didRefreshToken) {
              _retryLoadImage();
            }
          },
        );
      },
    );
  }

  /// if the error is 404 and the retry count is less than the max retries, it return a loading indicator.
  Widget _errorWidgetBuilder(BuildContext context, String url, Object error) {
    final retryCount = retryCounter.getRetryCount(url);
    _logImageEvent(
      'error_widget',
      {
        ...diagnosticImageErrorFields(
          url,
          source: 'CachedNetworkImage.errorWidget',
          error: error,
        ),
        'retryCount': retryCount,
        'willRetry': error is HttpExceptionWithStatus &&
            widget.retryErrorCodes.contains(error.statusCode) &&
            retryCount < widget.maxRetries,
      },
      warning: true,
    );
    if (error is HttpExceptionWithStatus) {
      if (widget.retryErrorCodes.contains(error.statusCode) &&
          retryCount < widget.maxRetries) {
        final fakeDownloadProgress = DownloadProgress(url, null, 0);
        return widget.progressIndicatorBuilder?.call(
              context,
              url,
              fakeDownloadProgress,
            ) ??
            const Center(
              child: _SensitiveContent(),
            );
      }

      if (error.statusCode == 422) {
        // Unprocessable Entity: Used when the server understands the request but cannot process it due to
        //semantic issues (e.g., sensitive keywords).
        return const _SensitiveContent();
      }
    }

    return widget.errorWidgetBuilder?.call(context, url, error) ??
        const SizedBox.shrink();
  }

  Map<String, String> _buildRequestHeader() {
    final header = <String, String>{};
    final token = _overrideAuthorizationAccessToken ??
        widget.userProfilePB?.authorizationAccessToken;
    final tokenSource = _overrideAuthorizationAccessToken != null
        ? 'refresh_override'
        : widget.userProfilePB?.authorizationAccessTokenSource ?? 'none';
    if (token != null && token.isNotEmpty) {
      header['Authorization'] = 'Bearer $token';
    }
    _logImageEvent(
      'headers_built',
      {
        'requestUrl': diagnosticRedactedUrl(widget.url),
        'hasToken': widget.userProfilePB?.token.isNotEmpty ?? false,
        'rawTokenLength': widget.userProfilePB?.token.length,
        'hasAuthorizationToken': token != null && token.isNotEmpty,
        'authorizationTokenLength': token?.length,
        'tokenSource': tokenSource,
        'usingRefreshedToken': _overrideAuthorizationAccessToken != null,
        'hasAuthorization': header.containsKey('Authorization'),
      },
    );
    return header;
  }

  Future<bool> _retryAfterTokenRefresh(Object error) async {
    if (error is! HttpExceptionWithStatus) {
      return false;
    }

    if (error.statusCode != 401 && error.statusCode != 403) {
      return false;
    }

    if (_didRetryAfterTokenRefresh || _isRefreshingAuthorizationToken) {
      _logImageEvent(
        'auth_retry_skipped',
        {
          'requestUrl': diagnosticRedactedUrl(widget.url),
          'statusCode': error.statusCode,
          'didRetryAfterTokenRefresh': _didRetryAfterTokenRefresh,
          'isRefreshingAuthorizationToken': _isRefreshingAuthorizationToken,
        },
        warning: true,
      );
      return false;
    }

    final generation = _imageLookup;
    _isRefreshingAuthorizationToken = true;
    try {
      final freshToken = await FileUploadService.forceRefreshAccessToken();
      if (!mounted || generation != _imageLookup) return false;
      if (freshToken == null || freshToken.isEmpty) {
        _logImageEvent(
          'auth_refresh_failed',
          {
            'requestUrl': diagnosticRedactedUrl(widget.url),
            'statusCode': error.statusCode,
            'reason': 'empty_token',
          },
          warning: true,
        );
        return false;
      }

      _didRetryAfterTokenRefresh = true;
      _overrideAuthorizationAccessToken = freshToken;
      _logImageEvent(
        'auth_refresh_retry',
        {
          'requestUrl': diagnosticRedactedUrl(widget.url),
          'statusCode': error.statusCode,
          'authorizationTokenLength': freshToken.length,
        },
        warning: true,
      );

      if (mounted) {
        setState(() {});
      }
      retryCounter.increment(widget.url);
      return true;
    } catch (refreshError) {
      _logImageEvent(
        'auth_refresh_failed',
        {
          ...diagnosticImageErrorFields(
            widget.url,
            source: 'ImageLoad.authRefresh',
            error: refreshError,
          ),
          'statusCode': error.statusCode,
        },
        warning: true,
        error: refreshError,
      );
      return false;
    } finally {
      if (generation == _imageLookup) _isRefreshingAuthorizationToken = false;
    }
  }

  void _retryLoadImage() {
    final retryCount = retryCounter.getRetryCount(widget.url);
    if (retryCount < widget.maxRetries) {
      final generation = _imageLookup;
      Future.delayed(widget.retryDuration, () {
        if (!mounted || generation != _imageLookup) return;
        _logImageEvent(
          'retry_scheduled',
          {
            'requestUrl': diagnosticRedactedUrl(widget.url),
            'retryCount': retryCount,
            'retryDelayMs': widget.retryDuration.inMilliseconds,
            'maxRetries': widget.maxRetries,
          },
          warning: true,
        );
        Log.debug(
          'Retry load image: ${widget.url}, retry count: $retryCount',
        );
        // Increment the retry count for the URL to trigger the image rebuild.
        retryCounter.increment(widget.url);
      });
    }
  }

  void _logImageEvent(
    String stage,
    Map<String, Object?> fields, {
    bool warning = false,
    Object? error,
  }) {
    logDiagnosticEvent(
      'ImageLoad',
      stage,
      {
        'traceId': traceId,
        ...diagnosticSafeUrlFields(widget.url),
        ...fields,
      },
      warning: warning,
      error: error,
    );
  }
}

/// This class is used to count the number of retries for a given URL.
@visibleForTesting
class FlowyNetworkRetryCounter with ChangeNotifier {
  FlowyNetworkRetryCounter._();

  factory FlowyNetworkRetryCounter() => _instance;
  static final _instance = FlowyNetworkRetryCounter._();

  final Map<String, int> _values = <String, int>{};
  Map<String, int> get values => {..._values};

  /// Get the retry count for a given URL.
  int getRetryCount(String url) => _values[url] ?? 0;

  /// Add a new URL to the retry counter. Don't call notifyListeners() here.
  ///
  /// This function will return a tag, use it to clear the retry count.
  /// Because the url may be the same, we need to add a unique tag to the url.
  String add(String url) {
    _values.putIfAbsent(url, () => 0);
    return url + uuid();
  }

  /// Increment the retry count for a given URL.
  void increment(String url) {
    final count = _values[url];
    if (count == null) {
      _values[url] = 1;
    } else {
      _values[url] = count + 1;
    }
    notifyListeners();
  }

  /// Clear the retry count for a given tag.
  void clear({
    required String tag,
    required String url,
    int? maxRetries,
  }) {
    _values.remove(tag);

    final retryCount = _values[url];
    if (maxRetries == null ||
        (retryCount != null && retryCount >= maxRetries)) {
      _values.remove(url);
    }

    // 定期清理过期的 URL，防止内存泄漏
    // 如果缓存超过 1000 个 URL，清理最旧的 500 个
    if (_values.length > 1000) {
      final keysToRemove = _values.keys.take(500).toList();
      for (final key in keysToRemove) {
        _values.remove(key);
      }
    }
  }

  /// Reset the retry counter.
  void reset() {
    _values.clear();
  }
}

class _SensitiveContent extends StatelessWidget {
  const _SensitiveContent();

  @override
  Widget build(BuildContext context) {
    return FlowyText(LocaleKeys.ai_contentPolicyViolation.tr());
  }
}
