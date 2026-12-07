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
const Duration EMOJI_SEND_COOLDOWN = Duration(milliseconds: 500);

/// Minimum time between accepting incoming reaction emojis from the same peer.
const Duration EMOJI_RECEIVE_COOLDOWN = Duration(milliseconds: 400);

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
