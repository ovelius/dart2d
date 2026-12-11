/// Reaction emojis available for quick-sending in matches (4x4 grid).
const List<String> REACTION_EMOJIS = <String>[
  '😂',
  '🔥',
  '💀',
  '😎',
  '😱',
  '👍',
  '😡',
  '❤️',
  '🤣',
  '💥',
  '🎯',
  '👀',
  '🤡',
  '🤯',
  '🥳',
  '🙏',
];

/// Minimum time between sending two reaction emojis from the local player.
const Duration EMOJI_SEND_COOLDOWN = Duration(milliseconds: 100);

/// Minimum time between accepting incoming reaction emojis from the same peer.
const Duration EMOJI_RECEIVE_COOLDOWN = Duration(milliseconds: 100);

/// Duration a reaction emoji speech bubble stays visible above a player sprite.
const double EMOJI_BUBBLE_DURATION = 2.8;

/// Maximum allowed `userMessage` length for an incoming emoji reaction message.
const int MAX_EMOJI_MESSAGE_LENGTH = 64;

/// Formats a reaction emoji broadcast message for [playerName].
String formatEmojiUserMessage(String playerName, String emoji) {
  return '$playerName: $emoji';
}

/// Extracts a whitelisted reaction emoji from a `userMessage` formatted as
/// `"<name>: <emoji>"`, or returns `null` if it is not a valid reaction emoji.
String? extractReactionEmoji(String message) {
  if (message.length > MAX_EMOJI_MESSAGE_LENGTH) {
    return null;
  }
  final int sep = message.lastIndexOf(': ');
  if (sep < 0) {
    return null;
  }
  final String candidate = message.substring(sep + 2).trim();
  for (final String emoji in REACTION_EMOJIS) {
    if (candidate == emoji) {
      return emoji;
    }
  }
  return null;
}

/// Duration a chat text speech bubble stays visible above a player sprite.
const double CHAT_BUBBLE_DURATION = 4.2;

/// Maximum character length for an in-game chat message body.
const int MAX_CHAT_TEXT_LENGTH = 80;

/// Minimum time between sending two chat messages from the local player.
const Duration CHAT_SEND_COOLDOWN = Duration(milliseconds: 300);

/// Minimum time between accepting incoming chat bubbles from the same peer.
const Duration CHAT_RECEIVE_COOLDOWN = Duration(milliseconds: 250);

/// Formats an in-game chat broadcast message for [playerName].
String formatChatUserMessage(String playerName, String text) {
  final String trimmed = text.trim();
  final String capped = trimmed.length > MAX_CHAT_TEXT_LENGTH
      ? trimmed.substring(0, MAX_CHAT_TEXT_LENGTH)
      : trimmed;
  return '$playerName: $capped';
}

/// Extracts `(senderName, text)` from a `"<name>: <text>"` chat message, or
/// returns `null` for empty/malformed strings or reaction emoji messages.
({String senderName, String text})? extractChatMessage(String message) {
  if (extractReactionEmoji(message) != null) {
    return null;
  }
  final int sep = message.indexOf(': ');
  if (sep <= 0) {
    return null;
  }
  final String senderName = message.substring(0, sep).trim();
  final String text = message.substring(sep + 2).trim();
  if (senderName.isEmpty || text.isEmpty) {
    return null;
  }
  final String capped = text.length > MAX_CHAT_TEXT_LENGTH
      ? text.substring(0, MAX_CHAT_TEXT_LENGTH)
      : text;
  return (senderName: senderName, text: capped);
}
