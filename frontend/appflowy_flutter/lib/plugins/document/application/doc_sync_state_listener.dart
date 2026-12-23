import 'dart:async';
import 'dart:typed_data';

import 'package:appflowy/core/notification/document_notification.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-notification/subject.pb.dart';
import 'package:appflowy_backend/rust_stream.dart';
import 'package:appflowy_result/appflowy_result.dart';

typedef DocumentSyncStateCallback = void Function(
  DocumentSyncStatePB syncState,
);

class DocumentSyncStateListener {
  DocumentSyncStateListener({
    required this.id,
  });

  final String id;
  // Only retain observations while a document is being watched. The UI's
  // initial Syncing state is not evidence of a backend notification.
  static final _observations = <String, _SyncObservation>{};
  static DocumentSyncState? latest(String id) => _observations[id]?.value;

  StreamSubscription<SubscribeObject>? _subscription;
  DocumentNotificationParser? _parser;
  DocumentSyncStateCallback? didReceiveSyncState;

  void start({
    DocumentSyncStateCallback? didReceiveSyncState,
    bool newAttempt = false,
  }) {
    this.didReceiveSyncState = didReceiveSyncState;
    if (_subscription != null) return;
    final observation = _observations[id] ??= _SyncObservation();
    observation.listeners++;
    if (newAttempt) observation.value = null;

    _parser = DocumentNotificationParser(
      id: id,
      callback: _callback,
    );
    _subscription = RustStreamReceiver.listen(
      (observable) => _parser?.parse(observable),
    );
  }

  void _callback(
    DocumentNotification ty,
    FlowyResult<Uint8List, FlowyError> result,
  ) {
    switch (ty) {
      case DocumentNotification.DidUpdateDocumentSyncState:
        result.map(
          (r) {
            final value = DocumentSyncStatePB.fromBuffer(r);
            _observations[id]?.value = value.value;
            didReceiveSyncState?.call(value);
          },
        );
        break;
      default:
        break;
    }
  }

  // Keep at most one background subscription per page for late notifications.
  Future<void> stopAfter(Duration grace) async {
    final observation = _observations[id]!;
    didReceiveSyncState = null;
    final previous = observation.background;
    observation.background = this;
    observation.expiry?.cancel();
    observation.expiry = Timer(grace, () {
      observation.background = null;
      observation.expiry = null;
      unawaited(stop());
    });
    if (previous != null && previous != this) await previous.stop();
  }

  Future<void> stop() async {
    final subscription = _subscription;
    if (subscription == null) return;
    _subscription = null;
    if (--_observations[id]!.listeners == 0) _observations.remove(id);
    await subscription.cancel();
  }
}

class _SyncObservation {
  int listeners = 0;
  Timer? expiry;
  DocumentSyncStateListener? background;
  DocumentSyncState? value;
}
