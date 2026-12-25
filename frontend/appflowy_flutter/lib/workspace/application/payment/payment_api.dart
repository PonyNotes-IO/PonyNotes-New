import 'dart:convert';

import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-error/code.pbenum.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:http/http.dart' as http;

import '../../../env/cloud_env.dart';
import '../../../startup/startup.dart';

/// 支付方式类型（用于后端接口的 paymentType 字段）
///
/// 注意：常量名使用小驼峰（与 PaymentMethod 枚举风格一致），
/// 常量值使用 snake_case / 自定义，对应后端 /api/payment/create 接口
/// 要求的 `paymentType` 字段取值：
///   - apple_pay       : iOS/macOS App Store 内购
///   - wechat_pay      : 桌面端微信支付
///   - wechat_app      : Android 微信App支付
///   - alipay_app      : Android 手机 App 支付（alipay.trade.app.pay → QUICK_MSECURITY_PAY）
///   - alipay_h5       : 桌面端 H5 网页支付（后端返回 HTML form）
///
/// 移动端 Android 必须传 alipay_app 才能拿到 orderInfo（app_id=&sign=&biz_content=...）
/// 供 Tobias.pay(orderInfo) 唤起支付宝 App；传其他值只会拿到 HTML/H5 URL，
/// PaymentUtil._payWithAlipay Android 分支会严格拒绝并提示错误。
class PaymentType {
  static const String applePay = 'apple_pay';
  static const String wechatPay = 'wechat_pay';
  static const String wechatApp = 'wechat_app';
  static const String alipayApp = 'alipay_app';
  static const String alipayH5 = 'alipay_h5';

  @Deprecated('Use PaymentType.alipayApp or PaymentType.alipayH5 instead')
  static const String alipay = alipayApp;
}

/// 支付开发测试模式配置
/// 
/// 开启此开关后，将跳过真实支付流程，直接模拟支付成功
/// 并调用后端接口更新用户会员权益
/// 
/// 警告：仅用于开发测试，生产环境必须设为 false！
class PaymentDevConfig {
  /// 是否启用开发测试模式（跳过真实支付）
  /// 设置为 true 后，点击"确认协议开通"将直接模拟支付成功
  static const bool enableTestMode = false;
  
  /// 模拟支付成功的延迟时间（毫秒），用于模拟支付查询轮询效果
  static const int mockPaymentDelayMs = 1500;
}

/// 创建支付订单入参
/// 根据接口文档：/api/payment/create
class PaymentCreateRequest {
  /// 支付金额（精确到分/元，按业务金额单位定义）- 必传
  final String amount;
  
  /// 支付类型（如微信/支付宝/银行卡等，传参值按业务枚举定义）- 必传
  final String paymentType;
  
  /// 用户信息（JSON/自定义格式，存储用户标识/账号等核心信息）- 必传
  /// 注意：接口要求为 String 类型（JSON 字符串格式）
  final String userInfo;
  
  /// 产品名称（支付对应的商品/服务名称）- 可选
  final String? productName;
  
  /// 方案ID（套餐/定价方案唯一标识）- 可选
  final String? planId;
  
  /// 计费类型（如按次/包月/包年等，传参值按业务枚举定义）- 可选
  final String? billingType;
  
  /// 微信开放ID（微信支付场景必传，非微信支付可空）- 可选
  /// 注意：接口字段名为 openid（小写d）
  final String? openid;
  
  /// 回调/跳转URL（支付成功/失败后的页面/接口地址）- 可选
  final String? url;

  const PaymentCreateRequest({
    required this.amount,
    required this.paymentType,
    required this.userInfo,
    this.productName,
    this.planId,
    this.billingType,
    this.openid,
    this.url,
  });

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{
      // 必传参数：确保 amount 始终存在
      // 注意：保持为数字类型，后端 BigDecimal 可以接收数字
      'amount': amount,
      'paymentType': paymentType,
      'userInfo': userInfo, // 已经是 JSON 字符串格式
    };
    
    // 只添加非空的可选参数
    if (productName != null && productName!.isNotEmpty) {
      json['productName'] = productName;
    }
    if (planId != null && planId!.isNotEmpty) {
      json['planId'] = planId;
    }
    if (billingType != null && billingType!.isNotEmpty) {
      json['billingType'] =
          paymentType == PaymentType.wechatApp || paymentType == PaymentType.alipayApp
              ? switch (billingType) {
                  'monthly' => '0',
                  'yearly' => '1',
                  _ => billingType,
                }
              : billingType;
    }
    if (openid != null && openid!.isNotEmpty) {
      json['openid'] = openid; // 注意：字段名是小写 openid
    }
    if (url != null && url!.isNotEmpty) {
      json['url'] = url;
    }
    
    return json;
  }
}

/// 支付订单数据（data 字段内容）
class PaymentOrderData {
  /// 订单号
  final String orderNo;

  /// 二维码URL（可能为 null）
  final String? qrCodeUrl;

  /// 过期时间
  final String? expireTime;

  /// 支付URL（HTML form 或 URL）
  final String? payUrl;

  /// 支付类型
  final String? payType;

  const PaymentOrderData({
    required this.orderNo,
    this.qrCodeUrl,
    this.expireTime,
    this.payUrl,
    this.payType,
  });

  factory PaymentOrderData.fromJson(Map<String, dynamic> json) {
    return PaymentOrderData(
      orderNo: (json['orderNo'] ?? json['orderId'] ?? json['id'] ?? '').toString(),
      qrCodeUrl: json['qrCodeUrl'] as String?,
      expireTime: json['expireTime'] as String?,
      payUrl: json['payUrl'] as String?,
      payType: json['payType'] as String?,
    );
  }

  /// 兼容旧版本的 orderId（使用 orderNo）
  String get orderId => orderNo;

  /// 检查是否有支付URL（HTML form 或 URL）
  bool get hasPayUrl => payUrl != null && payUrl!.isNotEmpty;

  /// 检查是否是 HTML form 格式
  bool get isHtmlForm => hasPayUrl && payUrl!.contains('<form');
}

/// 创建支付订单返回结果
/// 根据后端返回结构：{msg: "操作成功", code: 200, data: {orderNo, qrCodeUrl, expireTime, payUrl, payType}}
class PaymentCreateResponse {
  /// 响应消息
  final String msg;

  /// 响应码
  final int code;

  /// 订单数据
  final PaymentOrderData? data;

  const PaymentCreateResponse({
    required this.msg,
    required this.code,
    this.data,
  });

  /// 是否成功
  bool get isSuccess => code == 200 && data != null;

  /// 兼容旧版本的 orderId（使用 data.orderNo）
  String get orderId => data?.orderNo ?? '';

  /// 兼容旧版本的 orderNo
  String get orderNo => data?.orderNo ?? '';

  /// 兼容旧版本的 amount（从 data 中提取，如果存在）
  double get amount {
    // 如果 data 中有 amount 字段，使用它
    // 否则返回 0.0
    return 0.0;
  }

  /// 兼容旧版本的 payUrl
  String? get payUrl => data?.payUrl;

  /// 兼容旧版本的 qrCodeUrl
  String? get qrCodeUrl => data?.qrCodeUrl;

  /// 兼容旧版本的 expireTime
  String? get expireTime => data?.expireTime;

  /// 兼容旧版本的 payType
  String? get payType => data?.payType;

  /// 兼容旧版本的 hasPayUrl
  bool get hasPayUrl => data?.hasPayUrl ?? false;

  /// 兼容旧版本的 isHtmlForm
  bool get isHtmlForm => data?.isHtmlForm ?? false;

  factory PaymentCreateResponse.fromJson(Map<String, dynamic> json) {
    final msg = (json['msg'] as String?) ?? '操作成功';
    final code = (json['code'] as int?) ?? 200;

    PaymentOrderData? orderData;
    if (json['data'] is Map<String, dynamic>) {
      orderData = PaymentOrderData.fromJson(json['data'] as Map<String, dynamic>);
    }

    return PaymentCreateResponse(
      msg: msg,
      code: code,
      data: orderData,
    );
  }
}

/// 充值记录条目
class PaymentRecordItem {
  const PaymentRecordItem({
    required this.orderNo,
    required this.productName,
    required this.amount,
    required this.payTime,
    required this.createTime,
    required this.billingType,
    required this.paymentType,
    required this.status,
  });

  final String orderNo;
  final String productName;
  final double amount;
  final String payTime;
  final String createTime;
  final String billingType;
  final String paymentType;
  final String status;

  factory PaymentRecordItem.fromJson(Map<String, dynamic> json) {
    double parseAmount(dynamic value) {
      if (value == null) return 0.0;
      if (value is num) return value.toDouble();
      return double.tryParse(value.toString()) ?? 0.0;
    }

    String parseText(List<String> keys) {
      for (final key in keys) {
        final value = json[key];
        if (value != null && value.toString().isNotEmpty) {
          return value.toString();
        }
      }
      return '';
    }

    return PaymentRecordItem(
      orderNo: parseText(['orderNo', 'order_no', 'orderId', 'id']),
      productName: parseText(['productName', 'product_name', 'planName', 'plan_name', 'subject']),
      amount: parseAmount(json['amount'] ?? json['payAmount'] ?? json['pay_amount'] ?? json['price']),
      payTime: parseText(['payTime', 'pay_time', 'paidTime', 'paid_time', 'startTime', 'start_time']),
      createTime: parseText(['createTime', 'create_time', 'createdAt']),
      billingType: parseText(['billingType', 'billing_type']),
      paymentType: parseText(['paymentType', 'payment_type', 'payMethod', 'pay_method']),
      status: parseText(['status', 'payStatus', 'pay_status']),
    );
  }

  /// 兼容旧字段命名
  String get startTime => payTime;
  String get endTime => createTime;
  String get payMethod => paymentType;
}

/// 充值记录分页结果
class PaymentRecordPage {
  const PaymentRecordPage({
    required this.list,
    required this.total,
    required this.pageNum,
    required this.pageSize,
  });

  final List<PaymentRecordItem> list;
  final int total;
  final int pageNum;
  final int pageSize;

  factory PaymentRecordPage.fromJson(
    Map<String, dynamic> json, {
    required int fallbackPageNum,
    required int fallbackPageSize,
  }) {
    int parseInt(dynamic value, int fallback) {
      if (value is int) return value;
      if (value is num) return value.toInt();
      return int.tryParse(value?.toString() ?? '') ?? fallback;
    }

    final rawList = (json['list'] ?? json['rows']) as List<dynamic>? ?? const [];
    final records = <PaymentRecordItem>[];
    for (final item in rawList) {
      if (item is Map<String, dynamic>) {
        records.add(PaymentRecordItem.fromJson(item));
      } else if (item is Map) {
        records.add(
          PaymentRecordItem.fromJson(
            item.map((key, value) => MapEntry(key.toString(), value)),
          ),
        );
      }
    }

    return PaymentRecordPage(
      list: records,
      total: parseInt(json['total'], records.length),
      pageNum: parseInt(json['pageNum'] ?? json['page_num'], fallbackPageNum),
      pageSize: parseInt(json['pageSize'] ?? json['page_size'], fallbackPageSize),
    );
  }
}

/// 支付相关云端 API 调用
class PaymentApi {
  // Java 服务根地址，不带 /api；省略时沿用线上 /prod-api 网关。
  // 本地真机：--dart-define=PAYMENT_API_BASE_URL=http://192.168.1.96:9081
  static const _paymentApiBaseUrl =
      String.fromEnvironment('PAYMENT_API_BASE_URL');

  static Uri paymentApiUri(
    String baseUrl,
    String path, {
    String apiBaseUrl = _paymentApiBaseUrl,
  }) {
    final override = apiBaseUrl.trim();
    final server = Uri.parse(override.isEmpty ? baseUrl : override);
    if (!{'http', 'https'}.contains(server.scheme) ||
        server.host.isEmpty ||
        server.userInfo.isNotEmpty ||
        server.hasQuery ||
        server.hasFragment) {
      throw const FormatException('支付后端地址必须为不含账号、查询参数或片段的 HTTP(S) 地址');
    }
    final prefix = server.path.replaceFirst(RegExp(r'/+$'), '');
    return server.replace(
      path: '$prefix${override.isEmpty ? '/prod-api' : ''}$path',
    );
  }

  static Uri paymentStatusUri(
    String baseUrl,
    String orderNo, {
    String apiBaseUrl = _paymentApiBaseUrl,
  }) =>
      paymentApiUri(baseUrl, '/api/payment/status', apiBaseUrl: apiBaseUrl)
          .replace(queryParameters: {'orderNo': orderNo});

  static String parsePaymentStatus(dynamic data) {
    final value = data is Map ? data['status'] ?? data['orderStatus'] : data;
    final status = value is String ? value.toLowerCase() : '';
    if (!{'pending', 'success', 'paid', 'failed', 'expired', 'canceled', 'invalid'}
        .contains(status)) {
      throw const FormatException('支付订单状态无效');
    }
    return status;
  }

  /// 存储测试模式下的模拟订单信息（用于关联 planId 和 billingType）
  static final Map<String, Map<String, String>> _mockOrderInfo = {};
  
  /// 从原始 token 中提取 access_token
  /// 
  /// userProfile.token 可能是以下格式之一：
  /// 1. JSON 字符串: {"access_token": "xxx", "refresh_token": "yyy", ...}
  /// 2. 纯 JWT token: eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...
  /// 
  /// 此方法会尝试解析 JSON，如果是 JSON 格式则提取 access_token，
  /// 否则直接返回原始 token
  static String? _extractAccessToken(String? rawToken) {
    if (rawToken == null || rawToken.isEmpty) {
      return null;
    }
    try {
      // 尝试解析为 JSON
      final decoded = jsonDecode(rawToken);
      if (decoded is Map<String, dynamic>) {
        // 从 JSON 中提取 access_token
        final accessToken = decoded['access_token'] as String?;
        if (accessToken != null && accessToken.isNotEmpty) {
          Log.info('[PaymentApi] 从 JSON 中提取 access_token 成功');
          return accessToken;
        }
      }
    } catch (_) {
      // 不是 JSON，可能是纯 JWT token，直接返回
      Log.info('[PaymentApi] token 不是 JSON 格式，直接使用原始 token');
      return rawToken;
    }
    return null;
  }
  
  /// 调用后端 `/api/payment/create` 创建支付订单
  ///
  /// 接口文档：
  /// - 请求方式：POST
  /// - 接口地址：/api/payment/create
  /// - 返回格式：JSON (AjaxResult 统一响应格式)
  ///
  /// 必传参数：
  /// - amount: 支付金额（BigDecimal，精确到分/元）
  /// - paymentType: 支付类型（String，如微信/支付宝/银行卡等）
  /// - userInfo: 用户信息（String，JSON/自定义格式）
  ///
  /// 可选参数：
  /// - productName: 产品名称（String）
  /// - planId: 方案ID（String）
  /// - billingType: 计费类型（String，如按次/包月/包年等）
  /// - addonId: 附加项ID（String）
  /// - openid: 微信开放ID（String，微信支付场景必传）
  /// - url: 回调/跳转URL（String）
  static Future<FlowyResult<PaymentCreateResponse, FlowyError>>
      createPaymentOrder(
    PaymentCreateRequest request,
  ) async {
    // ==================== 开发测试模式 ====================
    // 跳过真实支付，生成模拟订单号
    if (PaymentDevConfig.enableTestMode) {
      Log.info('[PaymentApi] ⚠️ 开发测试模式已启用，跳过真实支付！');
      
      // 生成模拟订单号
      final mockOrderNo = 'test_${DateTime.now().millisecondsSinceEpoch}_${request.planId ?? 'plan'}';
      
      // 保存订单信息，用于后续更新会员权益
      _mockOrderInfo[mockOrderNo] = {
        'planId': request.planId ?? '',
        'billingType': request.billingType ?? 'monthly',
        'amount': request.amount,
      };
      
      Log.info('[PaymentApi] 创建模拟订单: $mockOrderNo');
      Log.info('[PaymentApi] 订单信息: planId=${request.planId}, billingType=${request.billingType}');
      
      // 返回模拟的订单创建成功响应（不带 payUrl，这样不会弹出支付页面）
      final mockResponse = PaymentCreateResponse(
        msg: '操作成功（测试模式）',
        code: 200,
        data: PaymentOrderData(
          orderNo: mockOrderNo,
          expireTime: null,
          payUrl: null, // 不设置 payUrl，避免打开浏览器
          payType: 'TEST',
        ),
      );
      
      return FlowyResult.success(mockResponse);
    }
    // ==================== 开发测试模式结束 ====================

    //旧版h5支付逻辑不通，不支持 -- todo 后期接入其他支付再使用
    return createOrder(request);
  }

  /// 查询当前用户充值记录
  ///
  /// GET https://www.xiaomabiji.com/prod-api/api/payment/myPaymentList?pageNum=1&pageSize=10
  /// Header: X-Client-Authorization: <access_token>
  static Future<FlowyResult<PaymentRecordPage, FlowyError>> getMyPaymentList({
    required int pageNum,
    required int pageSize,
  }) async {
    try {
      final cloudEnv = getIt<AppFlowyCloudSharedEnv>();
      final baseUrl = cloudEnv.appflowyCloudConfig.base_web_domain;
      final userProfileResult = await UserBackendService.getCurrentUserProfile();
      final userProfile = userProfileResult.fold(
        (profile) => profile,
        (error) => throw error,
      );
      final accessToken = _extractAccessToken(userProfile.token);
      if (accessToken == null || accessToken.isEmpty) {
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.UserUnauthorized
            ..msg = '请先登录再查询充值记录',
        );
      }
      final token = _normalizeToken(accessToken).trim();
      final uri = paymentApiUri(
        baseUrl,
        '/api/payment/myPaymentList',
      ).replace(
        queryParameters: {
          'pageNum': '$pageNum',
          'pageSize': '$pageSize',
        },
      );

      // 不允许网关重定向携带自定义凭据到其他主机。
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['X-Client-Authorization'] = token;
      final response = await http.Response.fromStream(await request.send());
      return parsePaymentRecordResponse(response, pageNum, pageSize);
    } on FlowyError catch (error) {
      return FlowyResult.failure(error);
    } on http.ClientException {
      return _recordFailure();
    } on FormatException {
      return _recordFailure();
    }
  }

  static FlowyResult<PaymentRecordPage, FlowyError> _recordFailure({
    bool unauthorized = false,
  }) =>
      FlowyResult.failure(
        FlowyError()
          ..code = unauthorized ? ErrorCode.UserUnauthorized : ErrorCode.Internal
          ..msg = unauthorized ? '充值记录身份验证失败，请重新登录' : '查询充值记录失败，请稍后重试',
      );

  static FlowyResult<PaymentRecordPage, FlowyError> parsePaymentRecordResponse(
    http.Response response,
    int pageNum,
    int pageSize,
  ) {
    final status = response.statusCode;
    if (status != 200) {
      return _recordFailure(unauthorized: status == 401 || status == 403);
    }
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return _recordFailure();
      final code = decoded['code'];
      if (code != 200 && code != 0) {
        final message = decoded['msg'] ?? decoded['message'];
        // 旧网关用 500 包装本地验签失败，新网关用 502 表示无法向 Cloud 验证账号。
        if (code == 502 ||
            (code == 500 && message is String &&
                message.contains('JWT signature does not match'))) {
          return FlowyResult.failure(
            FlowyError()
              ..code = ErrorCode.InvalidAuthConfig
              ..msg = '支付服务无法验证云端账号，请联系管理员检查支付网关及其云端地址。',
          );
        }
        return _recordFailure(unauthorized: code == 401 || code == 403);
      }

      final rawData = decoded['data'];
      final Map<String, dynamic> pageData;
      if (rawData is Map<String, dynamic>) {
        pageData = rawData;
      } else if (rawData is List) {
        pageData = <String, dynamic>{
          'rows': rawData,
          'total': rawData.length,
          'pageNum': pageNum,
          'pageSize': pageSize,
        };
      } else {
        pageData = decoded;
      }
      if ((pageData['list'] ?? pageData['rows']) is! List) {
        return _recordFailure();
      }

      final page = PaymentRecordPage.fromJson(
        pageData,
        fallbackPageNum: pageNum,
        fallbackPageSize: pageSize,
      );
      return FlowyResult.success(page);
    } on FormatException {
      return _recordFailure();
    }
  }

  static Future<FlowyResult<PaymentCreateResponse, FlowyError>> createOrder
      (PaymentCreateRequest request) async{
    try {
      final cloudEnv = getIt<AppFlowyCloudSharedEnv>();
      final baseUrl = cloudEnv.appflowyCloudConfig.base_url;
      // 2. 获取当前用户 Profile（包含 token）
      // final userProfileResult = await UserBackendService.getCurrentUserProfile();
      // final UserProfilePB userProfile = userProfileResult.fold(
      //   (profile) => profile,
      //   (error) => throw error,
      // );
      //
      // final token = userProfile.token;

      if (baseUrl.isEmpty && _paymentApiBaseUrl.trim().isEmpty) {
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.Internal
            ..msg = 'Missing server URL or auth token',
        );
      }

      final uri = paymentApiUri(baseUrl, '/api/payment/create');
      Log.info('[PaymentApi] Calling $uri');

      final payload = request.toJson();
      Log.info('[PaymentApi] Request payload: ${jsonEncode(payload)}');
      Log.info('[PaymentApi] Amount value: ${payload['amount']}, type: ${payload['amount'].runtimeType}');

      // 确保 payload 中包含所有必传字段
      if (!payload.containsKey('amount') || payload['amount'] == null) {
        Log.error('[PaymentApi] Amount is missing in payload!');
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.Internal
            ..msg = 'Amount is required but missing in request payload',
        );
      }

      // 根据错误信息，后端期望的是 request parameter（@RequestParam）
      // 这意味着参数应该在查询参数或表单数据中，而不是 JSON body
      // 对于 BigDecimal，Spring Boot 通常接收字符串格式的数字

      // 将 amount 转换为字符串格式（BigDecimal 在后端通常接收字符串）
      final formData = <String, String>{};

      // 处理 amount：转换为字符串，保留两位小数
      final amountValue = payload['amount'];
      if (amountValue is num) {
        formData['amount'] = amountValue.toStringAsFixed(2);
      } else {
        formData['amount'] = amountValue.toString();
      }

      // 处理 paymentType
      formData['paymentType'] = payload['paymentType'] as String;

      // 处理 userInfo（已经是 JSON 字符串）
      formData['userInfo'] = payload['userInfo'] as String;

      // 处理可选参数
      if (payload['productName'] != null && (payload['productName'] as String).isNotEmpty) {
        formData['productName'] = payload['productName'] as String;
      }
      if (payload['planId'] != null && (payload['planId'] as String).isNotEmpty) {
        formData['planId'] = payload['planId'] as String;
      }
      if (payload['billingType'] != null && (payload['billingType'] as String).isNotEmpty) {
        formData['billingType'] = payload['billingType'] as String;
      }
      if (payload['openid'] != null && (payload['openid'] as String).isNotEmpty) {
        formData['openid'] = payload['openid'] as String;
      }
      if (payload['url'] != null && (payload['url'] as String).isNotEmpty) {
        formData['url'] = payload['url'] as String;
      }

      Log.info('[PaymentApi] Form data: $formData');
      Log.info('[PaymentApi] Amount (form): ${formData['amount']}');

      // 使用表单格式发送（application/x-www-form-urlencoded）
      final response = await http.post(
        uri,
        headers: <String, String>{
          'Content-Type': 'application/x-www-form-urlencoded',
          // 'Authorization': 'Bearer $token',
        },
        body: formData.entries
            .map((e) => '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}')
            .join('&'),
      );

      Log.info('[PaymentApi] Response status: ${response.statusCode}');
      Log.info('[PaymentApi] Response body: ${response.body}');

      if (response.statusCode == 200) {
        if (response.body.isEmpty) {
          return FlowyResult.failure(
            FlowyError()
              ..code = ErrorCode.Internal
              ..msg = 'Empty response body from /api/payment/create',
          );
        }

        final Map<String, dynamic> json =
        jsonDecode(response.body) as Map<String, dynamic>;

        // 解析响应
        final result = PaymentCreateResponse.fromJson(json);

        // 检查响应是否成功
        if (!result.isSuccess) {
          Log.error('[PaymentApi] Create payment order failed: code=${result.code}, msg=${result.msg}');
          return FlowyResult.failure(
            FlowyError()
              ..code = ErrorCode.Internal
              ..msg = result.msg,
          );
        }

        // 检查订单数据是否存在
        if (result.data == null) {
          Log.error('[PaymentApi] Order data is null in response: $json');
          return FlowyResult.failure(
            FlowyError()
              ..code = ErrorCode.FailedToParseQuery
              ..msg = '订单数据为空',
          );
        }

        // 检查订单号
        if (result.orderNo.isEmpty) {
          Log.error('[PaymentApi] orderNo is empty in response: $json');
          return FlowyResult.failure(
            FlowyError()
              ..code = ErrorCode.FailedToParseQuery
              ..msg = '订单号为空',
          );
        }

        Log.info('[PaymentApi] Payment order created successfully: orderNo=${result.orderNo}, hasPayUrl=${result.hasPayUrl}');
        return FlowyResult.success(result);
      } else {
        final errorMsg = response.body.isNotEmpty
            ? response.body
            : 'Failed to create payment order (HTTP ${response.statusCode})';
        Log.error('[PaymentApi] Create payment order failed: $errorMsg');
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.Internal
            ..msg = errorMsg,
        );
      }
    } catch (e, s) {
      Log.error('[PaymentApi] Exception when creating payment order: $e\n$s');
      return FlowyResult.failure(
        FlowyError()
          ..code = ErrorCode.Internal
          ..msg = 'Failed to create payment order: $e',
      );
    }
  }

  /// 查询支付订单状态
  /// 
  /// [orderNo] 订单号
  /// 返回订单状态：pending（待支付）、paid（已支付）、failed（失败）、expired（已过期）
  static Future<FlowyResult<String, FlowyError>> queryPaymentStatus(
    String orderNo,
  ) async {
    // ==================== 开发测试模式 ====================
    // 直接返回支付成功，并调用后端接口更新会员权益
    if (PaymentDevConfig.enableTestMode && orderNo.startsWith('test_')) {
      Log.info('[PaymentApi] ⚠️ 开发测试模式：模拟支付成功 orderNo=$orderNo');
      
      // 添加一点延迟，模拟真实支付场景
      await Future.delayed(Duration(milliseconds: PaymentDevConfig.mockPaymentDelayMs));
      
      // 获取之前保存的订单信息
      final orderInfo = _mockOrderInfo[orderNo];
      if (orderInfo != null) {
        final planId = orderInfo['planId'] ?? '';
        final billingType = orderInfo['billingType'] ?? 'monthly';
        
        // 会员升级
        Log.info('[PaymentApi] 测试模式：调用后端更新会员订阅 planId=$planId, billingType=$billingType');
        final subscribeResult = await _updateSubscriptionInTestMode(planId, billingType);
        if (subscribeResult.isFailure) {
          final error = subscribeResult.fold((_) => null, (e) => e);
          Log.error('[PaymentApi] 测试模式：更新会员订阅失败 ${error?.msg}');
          // 即使更新失败，也返回支付成功，让用户可以重新刷新
        }
        
        // 清理订单信息
        _mockOrderInfo.remove(orderNo);
      }
      
      return FlowyResult.success('paid');
    }
    // ==================== 开发测试模式结束 ====================
    
    try {
      // 1. 获取当前云端配置（拿到 serverUrl）
      final cloudEnv = getIt<AppFlowyCloudSharedEnv>();
      final baseUrl = cloudEnv.appflowyCloudConfig.base_url;
      // 2. 获取当前用户 Profile（包含 token）
      final userProfileResult = await UserBackendService.getCurrentUserProfile();
      final UserProfilePB userProfile = userProfileResult.fold(
        (profile) => profile,
        (error) => throw error,
      );

      final token = _extractAccessToken(userProfile.token);

      if ((baseUrl.isEmpty && _paymentApiBaseUrl.trim().isEmpty) ||
          token == null ||
          token.isEmpty) {
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.Internal
            ..msg = 'Missing server URL or auth token',
        );
      }

      final uri = paymentStatusUri(baseUrl, orderNo);
      Log.info('[PaymentApi] Querying payment status: $uri');

      final response = await http.get(
        uri,
        headers: <String, String>{
          'Authorization': 'Bearer $token',
        },
      );

      Log.info('[PaymentApi] Query response status: ${response.statusCode}');
      Log.info('[PaymentApi] Query response body: ${response.body}');

      if (response.statusCode == 200) {
        if (response.body.isEmpty) {
          return FlowyResult.failure(
            FlowyError()
              ..code = ErrorCode.Internal
              ..msg = 'Empty response body from /api/payment/query',
          );
        }

        final Map<String, dynamic> json =
            jsonDecode(response.body) as Map<String, dynamic>;
        
        final code = json['code'] as int? ?? 200;
        if (code != 200) {
          final msg = json['msg'] as String? ?? '查询失败';
          Log.error('[PaymentApi] Query payment status failed: code=$code, msg=$msg');
          return FlowyResult.failure(
            FlowyError()
              ..code = ErrorCode.Internal
              ..msg = msg,
          );
        }

        // 解析订单状态
        final data = json['data'];
        if (data == null) {
          return FlowyResult.failure(
            FlowyError()
              ..code = ErrorCode.FailedToParseQuery
              ..msg = '订单数据为空',
          );
        }

        // 订单状态字段可能是 status 或 orderStatus
        final status = parsePaymentStatus(data);
        Log.info('[PaymentApi] Payment status: $status');
        return FlowyResult.success(status);
      } else {
        final errorMsg = response.body.isNotEmpty
            ? response.body
            : 'Failed to query payment status (HTTP ${response.statusCode})';
        Log.error('[PaymentApi] Query payment status failed: $errorMsg');
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.Internal
            ..msg = errorMsg,
        );
      }
    } catch (e, s) {
      Log.error('[PaymentApi] Exception when querying payment status: $e\n$s');
      return FlowyResult.failure(
        FlowyError()
          ..code = ErrorCode.Internal
          ..msg = 'Failed to query payment status: $e',
      );
    }
  }

  /// 测试模式：调用后端接口更新会员订阅
  /// 
  /// [planId] 套餐 ID
  /// [billingType] 计费类型：monthly 或 yearly
  static Future<FlowyResult<void, FlowyError>> _updateSubscriptionInTestMode(
    String planId,
    String billingType,
  ) async {
    try {
      // 获取云端配置
      final cloudConfigResult = await UserEventGetCloudConfig().send();
      final cloudConfig = cloudConfigResult.fold(
        (config) => config,
        (error) => throw error,
      );

      final baseUrl = cloudConfig.serverUrl;
      if (baseUrl.isEmpty) {
        Log.error('[PaymentApi] 测试模式：serverUrl 为空');
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.Internal
            ..msg = 'Server URL is empty',
        );
      }

      // 获取当前用户 Profile（包含 token）
      final userProfileResult = await UserBackendService.getCurrentUserProfile();
      final UserProfilePB userProfile = userProfileResult.fold(
        (profile) => profile,
        (error) => throw error,
      );

      // 从 userProfile.token 中提取真正的 access_token
      // userProfile.token 可能是 JSON 格式 {"access_token": "xxx", ...}
      final accessToken = _extractAccessToken(userProfile.token);
      if (accessToken == null || accessToken.isEmpty) {
        Log.error('[PaymentApi] 测试模式：无法提取 access_token');
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.Internal
            ..msg = 'Failed to extract access token',
        );
      }

      // 调用后端的 subscribe 接口
      // POST /api/subscription/subscribe
      // Body: { "plan_id": 2, "billing_type": "monthly" }
      final uri = Uri.parse('$baseUrl/api/subscription/subscribe');
      Log.info('[PaymentApi] 测试模式：调用 $uri');

      final requestBody = jsonEncode({
        'plan_id': int.tryParse(planId) ?? 1,
        'billing_type': billingType,
      });
      Log.info('[PaymentApi] 测试模式：请求体 $requestBody');

      final response = await http.post(
        uri,
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $accessToken',
        },
        body: requestBody,
      );

      Log.info('[PaymentApi] 测试模式：响应状态 ${response.statusCode}');
      Log.info('[PaymentApi] 测试模式：响应内容 ${response.body}');

      if (response.statusCode == 200) {
        Log.info('[PaymentApi] 测试模式：会员订阅更新成功！');
        return FlowyResult.success(null);
      } else {
        final errorMsg = response.body.isNotEmpty
            ? response.body
            : 'Failed to update subscription (HTTP ${response.statusCode})';
        Log.error('[PaymentApi] 测试模式：更新会员订阅失败 $errorMsg');
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.Internal
            ..msg = errorMsg,
        );
      }
    } catch (e, s) {
      Log.error('[PaymentApi] 测试模式：更新会员订阅异常 $e\n$s');
      return FlowyResult.failure(
        FlowyError()
          ..code = ErrorCode.Internal
          ..msg = 'Failed to update subscription: $e',
      );
    }
  }


  /// 将 token 归一化：如果是 JSON 字符串，提取 access_token；否则直接返回
  static String _normalizeToken(String token) {
    if (token.isEmpty) return token;
    if (token.trim().startsWith('{')) {
      try {
        final map = jsonDecode(token);
        if (map is Map && map['access_token'] is String) {
          return map['access_token'] as String;
        }
      } catch (_) {
        // ignore parse errors, fallback to raw token
      }
    }
    return token;
  }

  // ======================================================================
  // StoreKit 2 内购服务端校验接口
  // 对接：POST /api/payment/apple/verify  与  POST /api/payment/apple/restore
  //
  // 规范（三条红线）：
  //   1) App 购买时必须把 appAccountToken 设为 userUuid（标准 UUID），
  //      以便后端 server-to-server 通知掉单时靠它认人。
  //   2) 只有在 verify 接口返回 code==200 之后才能 finish()
  //      （in_app_purchase 的 completePurchase），否则扣款掉单时
  //      苹果不再重发该交易。
  //   3) App 内不解析金额、不自行判断开通，套餐/金额/签名校验全以后端
  //      verify 返回为准。
  // ======================================================================

  static const String _kAppleVerifyPath = '/api/payment/apple/verify';
  static const String _kAppleRestorePath = '/api/payment/apple/restore';
  static const String _kSubscriptionPath = '/api/ponynotes/order/subscription';

  /// 提交 StoreKit 2 签名交易给后端验签 / 开通订阅。
  ///
  /// [userInfo]   用户 UUID（标准格式，对应购买时的 appAccountToken）
  /// [transaction] 签名交易的 jwsRepresentation 字符串
  ///
  /// 后端成功返回 code==200 → App 再调 transaction.finish() / completePurchase。
  /// 后端失败 / 网络异常 → 抛异常，由上层保留交易不 finish，下次启动
  /// 通过 purchaseStream 自动重试。
  ///
  /// 该接口是幂等的：同一苹果交易号重复提交返回原订单。
  static Future<FlowyResult<Map<String, dynamic>, FlowyError>> appleVerify({
    required String userInfo,
    required String transaction,
  }) async {
    try {
      final (baseUrl, token) = await _resolveBaseUrlAndToken();
      if (baseUrl.isEmpty || token.isEmpty) {
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.Internal
            ..msg = 'Apple verify: 缺少服务器地址或客户端 token',
        );
      }
      final uri = paymentApiUri(baseUrl, _kAppleVerifyPath);

      // 后端用 @RequestParam 接收（form 或 query 字段），必须按
      // application/x-www-form-urlencoded 发送。
      // 如果 Content-Type 和 body 不一致，Spring 会报：
      //   "Required request parameter 'userInfo' ... is not present"
      final body = <String, String>{
        'userInfo': userInfo,
        'transaction': transaction,
      };
      Log.info('[PaymentApi] POST $uri (form) — userInfo=$userInfo, '
          'transactionLen=${transaction.length}');

      final response = await http.post(
        uri,
        headers: <String, String>{
          'Content-Type': 'application/x-www-form-urlencoded; charset=utf-8',
          'X-Client-Authorization': token,
        },
        body: body,
      );

      return _parseJsonResponse(
        response,
        successMessage: 'Apple verify success',
        fallbackError: 'Apple verify failed',
        requireDataNonNull: false,
      );
    } catch (e, s) {
      Log.error('[PaymentApi] appleVerify exception: $e\n$s');
      return FlowyResult.failure(
        FlowyError()
          ..code = ErrorCode.Internal
          ..msg = 'Apple verify 异常: ${e.toString()}',
      );
    }
  }

  /// 恢复购买：把 `Transaction.currentEntitlements` 中所有已验证交易
  /// 的 jwsRepresentation 批量提交给后端，后端按 userInfo 关联账号
  /// 并返回已开通的订单列表。
  ///
  /// [userInfo]      当前登录用户的 UUID（标准格式）
  /// [transactions]  jws 字符串数组
  static Future<FlowyResult<dynamic, FlowyError>> appleRestore({
    required String userInfo,
    required List<String> transactions,
  }) async {
    try {
      final (baseUrl, token) = await _resolveBaseUrlAndToken();
      if (baseUrl.isEmpty || token.isEmpty) {
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.Internal
            ..msg = 'Apple restore: 缺少服务器地址或客户端 token',
        );
      }
      final uri = paymentApiUri(baseUrl, _kAppleRestorePath).replace(
        queryParameters: <String, String>{'userInfo': userInfo},
      );

      final body = jsonEncode(transactions);
      Log.info('[PaymentApi] POST $uri — transactions=${transactions.length}');

      final response = await http.post(
        uri,
        headers: <String, String>{
          'Content-Type': 'application/json',
          'X-Client-Authorization': token,
        },
        body: body,
      );

      return _parseJsonResponse(
        response,
        successMessage: 'Apple restore success',
        fallbackError: 'Apple restore failed',
        requireDataNonNull: false,
      );
    } catch (e, s) {
      Log.error('[PaymentApi] appleRestore exception: $e\n$s');
      return FlowyResult.failure(
        FlowyError()
          ..code = ErrorCode.Internal
          ..msg = 'Apple restore 异常: ${e.toString()}',
      );
    }
  }

  /// 刷新本地会员订阅状态（对应规范 ⑥ 与 退款/到期被动处理）。
  ///
  /// 退款/自动续费到期/失败全由 App Store V2 server-to-server 通知
  /// 驱动后端处理，App 端只负责 GET 本接口同步展示。
  static Future<FlowyResult<Map<String, dynamic>, FlowyError>>
      getSubscription() async {
    try {
      final (baseUrl, token) = await _resolveBaseUrlAndToken();
      if (baseUrl.isEmpty || token.isEmpty) {
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.Internal
            ..msg = 'getSubscription: 缺少服务器地址或客户端 token',
        );
      }
      final uri = paymentApiUri(baseUrl, _kSubscriptionPath);

      final response = await http.get(
        uri,
        headers: <String, String>{
          'Content-Type': 'application/json',
          'X-Client-Authorization': token,
        },
      );

      return _parseJsonResponse(
        response,
        successMessage: 'getSubscription success',
        fallbackError: 'getSubscription failed',
        requireDataNonNull: false,
      );
    } catch (e, s) {
      Log.error('[PaymentApi] getSubscription exception: $e\n$s');
      return FlowyResult.failure(
        FlowyError()
          ..code = ErrorCode.Internal
          ..msg = '获取订阅状态异常: ${e.toString()}',
      );
    }
  }

  // ------------------------------ 内部辅助 ------------------------------

  /// 统一解析后端 {code, msg, data} 结构。
  ///
  /// - HTTP 2xx 且 json.code == 200 → 返回 data 字段（可能为 null）
  /// - 其他情况 → 返回 FlowyError，msg 优先取后端消息
  static Future<FlowyResult<Map<String, dynamic>, FlowyError>>
      _parseJsonResponse(
    http.Response response, {
    required String successMessage,
    required String fallbackError,
    required bool requireDataNonNull,
  }) async {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final msg = response.body.isNotEmpty ? response.body : fallbackError;
      Log.error('[PaymentApi] HTTP ${response.statusCode}: $msg');
      return FlowyResult.failure(
        FlowyError()
          ..code = ErrorCode.Internal
          ..msg = '$fallbackError (HTTP ${response.statusCode})',
      );
    }

    Map<String, dynamic> json;
    try {
      json = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (e) {
      Log.error('[PaymentApi] Response JSON decode error: $e');
      return FlowyResult.failure(
        FlowyError()
          ..code = ErrorCode.Internal
          ..msg = '后端响应格式错误: ${e.toString()}',
      );
    }

    final code = (json['code'] as num?)?.toInt() ?? 200;
    final msg = (json['msg'] as String?) ?? '';
    final data = json['data'];

    if (code != 200) {
      Log.error('[PaymentApi] $fallbackError — code=$code, msg=$msg');
      return FlowyResult.failure(
        FlowyError()
          ..code = ErrorCode.Internal
          ..msg = msg.isNotEmpty ? msg : fallbackError,
      );
    }

    final Map<String, dynamic> resultData;
    if (data == null) {
      if (requireDataNonNull) {
        Log.error('[PaymentApi] $fallbackError — data 为空');
        return FlowyResult.failure(
          FlowyError()
            ..code = ErrorCode.FailedToParseQuery
            ..msg = '后端返回数据为空',
        );
      }
      resultData = <String, dynamic>{};
    } else if (data is Map<String, dynamic>) {
      resultData = data;
    } else {
      // data 为数组或其他类型 → 包装一下方便上层消费
      resultData = <String, dynamic>{'payload': data};
    }

    Log.info('[PaymentApi] $successMessage — raw data type: '
        '${data.runtimeType}');
    return FlowyResult.success(resultData);
  }

  /// 取 baseUrl + 标准 Bearer token（或已抽取的 access_token）。
  static Future<(String baseUrl, String token)> _resolveBaseUrlAndToken() async {
    try {
      final cloudEnv = getIt<AppFlowyCloudSharedEnv>();
      var baseUrl = _paymentApiBaseUrl.trim();
      if (baseUrl.isEmpty) {
        baseUrl = cloudEnv.appflowyCloudConfig.base_url;
      }
      if (baseUrl.isEmpty) {
        final cloudConfigResult = await UserEventGetCloudConfig().send();
        baseUrl = cloudConfigResult.fold(
          (config) => config.serverUrl,
          (_) => '',
        );
      }

      final userProfileResult = await UserBackendService.getCurrentUserProfile();
      final userProfile = userProfileResult.fold((p) => p, (_) => null);
      final accessToken = userProfile == null
          ? null
          : _extractAccessToken(userProfile.token);
      final token = accessToken == null || accessToken.isEmpty
          ? ''
          : _normalizeToken(accessToken);

      return (baseUrl, token);
    } catch (e, s) {
      Log.error('[PaymentApi] _resolveBaseUrlAndToken failed: $e\n$s');
      return ('', '');
    }
  }

}
