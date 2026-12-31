import 'package:appflowy/features/agent/application/agent_error.dart';

Map<String, dynamic> creditData(Map<String, dynamic> response) {
  if (!response.containsKey('data')) return response;
  final data = response['data'];
  if (data is Map<String, dynamic>) return data;
  throw const FormatException('Invalid AI credit response');
}

String? creditAmount(Object? value) {
  if (value is! String) return null;
  final match = RegExp(r'^([0-9]{1,14})(?:\.([0-9]{1,4}))?$').firstMatch(value);
  if (match == null || match.end != value.length) return null;
  final fraction = (match[2] ?? '').padRight(4, '0');
  final cents = int.parse(match[1]!) * 100 +
      int.parse(fraction.substring(0, 2)) +
      (int.parse(fraction[2]) >= 5 ? 1 : 0);
  return '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';
}

String? creditText(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

int? _token(Object? value) => value is int && value >= 0 ? value : null;

// Historical rates can have more precision than settled credit amounts.
String? _rate(Object? value) {
  final rate = value is num ? value.toString() : creditText(value);
  return rate != null && RegExp(r'^[0-9]+(?:\.[0-9]+)?$').hasMatch(rate)
      ? rate
      : null;
}

DateTime? creditTime(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;

bool creditUnavailable(Object error) =>
    error is AgentRequestError &&
    (const {404, 405, 410, 501}.contains(error.statusCode) ||
        const {
          'AI_BILLING_DISABLED',
          'AI_AGENT_USAGE_DISABLED',
          'AI_CREDITS_DISABLED',
        }.contains(error.code));

class CreditTokenUsage {
  const CreditTokenUsage({this.input, this.cached, this.output});

  factory CreditTokenUsage.read(
    Map data, {
    required String inputKey,
    required String cacheKey,
    required String outputKey,
  }) {
    final input = _token(data[inputKey]);
    final cached = _token(data[cacheKey]);
    return CreditTokenUsage(
      input: input,
      cached:
          cached != null && (input == null || cached <= input) ? cached : null,
      output: _token(data[outputKey]),
    );
  }

  // Native Agent completion/history describes observed usage for a reply.
  // An absent native cache counter is ambiguous across multiple model calls.
  static CreditTokenUsage? agentReply(Object? data) {
    if (data is! Map) return null;
    final input = _token(data['prompt_tokens']);
    final output = _token(data['completion_tokens']);
    final total = _token(data['total_tokens']);
    if (input == null ||
        output == null ||
        total == null ||
        total == 0 ||
        input + output != total) {
      return null;
    }
    final reportedCache =
        _token(data['cache_read_tokens'] ?? data['cached_tokens']);
    return CreditTokenUsage(
      input: input,
      output: output,
      cached:
          reportedCache != null && reportedCache > 0 && reportedCache <= input
              ? reportedCache
              : null,
    );
  }

  final int? input;
  final int? cached;
  final int? output;

  bool get hasCounts => input != null || cached != null || output != null;

  int? get uncached => switch ((input, cached)) {
        (final int input, final int cached) => input - cached,
        _ => null,
      };
}

class CreditLedgerEntry {
  CreditLedgerEntry(Map data)
      : id = _token(data['id']),
        kind = creditText(data['kind']),
        status = creditText(data['status']),
        time = creditTime(data['time']),
        model = creditText(data['model']),
        scene = creditText(data['scene']),
        requestId = creditText(data['request_id']),
        priceVersion = creditText(data['version']),
        expires = creditTime(data['expires_at']),
        amount = creditAmount(data['amount']),
        charged = creditAmount(data['total']),
        unitInput = _rate(data['unit_input']),
        unitCached = _rate(data['unit_cached']),
        unitOutput = _rate(data['unit_output']),
        markup = _rate(data['markup']),
        debits = switch (data['debits']) {
          final List values =>
            values.whereType<Map>().map(CreditLedgerDebit.new).toList(),
          _ => const <CreditLedgerDebit>[],
        },
        usage = switch (data['usage']) {
          final Map usage => CreditTokenUsage.read(
              usage,
              inputKey: 'input',
              cacheKey: 'cached',
              outputKey: 'output',
            ),
          _ => const CreditTokenUsage(),
        };

  final int? id;
  final String? kind;
  final String? status;
  final DateTime? time;
  final String? model;
  final String? scene;
  final String? requestId;
  final String? priceVersion;
  final DateTime? expires;
  final String? amount;
  final String? charged;
  final String? unitInput;
  final String? unitCached;
  final String? unitOutput;
  final String? markup;
  final List<CreditLedgerDebit> debits;
  final CreditTokenUsage usage;
}

class CreditLedgerDebit {
  CreditLedgerDebit(Map data)
      : source = creditText(data['source']),
        amount = creditAmount(data['amount']),
        expires = creditTime(data['expires_at']);

  final String? source;
  final String? amount;
  final DateTime? expires;
}

class AgentCreditCall {
  AgentCreditCall(Map data)
      : time = creditTime(data['created_at']),
        model = creditText(data['model']),
        usage = CreditTokenUsage.read(
          data,
          inputKey: 'input_tokens',
          cacheKey: 'cached_tokens',
          outputKey: 'output_tokens',
        ),
        estimate = creditAmount(data['estimated_credits']);

  final DateTime? time;
  final String? model;
  final CreditTokenUsage usage;
  final String? estimate;
}

class CreditPage<T, C> {
  const CreditPage(this.items, this.nextCursor);

  final List<T> items;
  final C? nextCursor;

  static CreditPage<CreditLedgerEntry, int> ledger(
    Map<String, dynamic> data,
    int? cursor,
  ) {
    final items = _creditItems(data).map(CreditLedgerEntry.new).toList();
    // P0 returns up to 40 entries and has no explicit next_cursor.
    final next = data.containsKey('next_cursor')
        ? _token(data['next_cursor'])
        : items.length == 40
            ? items.last.id
            : null;
    return CreditPage(
      items,
      next != null && (cursor == null || next < cursor) ? next : null,
    );
  }

  static CreditPage<AgentCreditCall, String> agent(
    Map<String, dynamic> data,
    String? cursor,
  ) {
    final items = _creditItems(data).map(AgentCreditCall.new).toList();
    final next = data['next_cursor'];
    if (!data.containsKey('next_cursor') ||
        (next != null && (next is! String || next.trim().isEmpty))) {
      throw const FormatException('Invalid agent usage cursor');
    }
    return CreditPage(items, next is String && next != cursor ? next : null);
  }

  static Iterable<Map> _creditItems(Map<String, dynamic> data) {
    final items = data['items'];
    if (items is! List || items.any((item) => item is! Map)) {
      throw const FormatException('Invalid AI credit records');
    }
    return items.cast<Map>();
  }
}
