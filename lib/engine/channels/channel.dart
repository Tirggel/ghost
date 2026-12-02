// Ghost — Channel base interface.

import 'envelope.dart';

/// Action button attached to an outgoing channel message (e.g. Telegram inline button).
class ChannelActionButton {
  const ChannelActionButton({
    required this.label,
    required this.callbackData,
  });

  final String label;
  final String callbackData;
}

/// Interactive button callback event triggered by a user inside a channel.
class ChannelActionEvent {
  const ChannelActionEvent({
    required this.channelType,
    required this.senderId,
    required this.callbackData,
    this.groupId,
    this.messageId,
  });

  final String channelType;
  final String senderId;
  final String callbackData;
  final String? groupId;
  final String? messageId;
}

/// Abstract base class for messaging channels.
///
/// Each channel (Telegram, Discord, etc.) implements this interface
/// to provide a unified API for the Gateway.
abstract class Channel {
  /// Channel type identifier (e.g., "telegram", "discord").
  String get type;

  /// Display name for this channel.
  String get displayName;

  /// Whether this channel is currently connected and running.
  bool get isConnected;

  /// Connect and start listening for messages.
  Future<void> connect();

  /// Disconnect and stop listening.
  Future<void> disconnect();

  /// Send a message via this channel.
  Future<void> sendMessage({
    required String peerId,
    required String content,
    String? groupId,
    List<MediaAttachment>? media,
  });

  /// Send a message with optional interactive action buttons (falls back to
  /// plain [sendMessage] on channels without native button support).
  Future<void> sendMessageWithActions({
    required String peerId,
    required String content,
    String? groupId,
    List<MediaAttachment>? media,
    List<ChannelActionButton>? actions,
  }) {
    return sendMessage(
      peerId: peerId,
      content: content,
      groupId: groupId,
      media: media,
    );
  }

  /// Register a callback for incoming messages.
  void onMessage(void Function(Envelope envelope) handler);

  /// Register a callback for interactive button actions (optional per channel).
  void onAction(void Function(ChannelActionEvent event) handler) {}

  /// Register a callback for terminal channel errors.
  void onError(void Function(String message) handler) {}

  /// Get the connection status info.
  Map<String, dynamic> getStatus() => {
        'type': type,
        'displayName': displayName,
        'isConnected': isConnected,
      };
}
