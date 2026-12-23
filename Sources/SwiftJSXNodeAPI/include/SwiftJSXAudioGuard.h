#pragma once
// AVAudioEngine reports some failures by raising Objective-C exceptions, which Swift can't
// catch: a player started while the output has no I/O cycle (a phone call, an interruption,
// a route in between), or a microphone tap whose format just changed with the route. Left
// alone they end the app, so these calls catch them and say whether it worked.

#ifdef __OBJC__
#import <AVFAudio/AVFAudio.h>

NS_ASSUME_NONNULL_BEGIN

/// `[player play]`; NO if it raised.
BOOL swiftjsx_audio_play(AVAudioPlayerNode *player);

/// Taps bus 0 of `node`; NO if it raised.
BOOL swiftjsx_audio_install_tap(AVAudioNode *node, AVAudioFrameCount bufferSize, AVAudioFormat *_Nullable format,
                                AVAudioNodeTapBlock block);

NS_ASSUME_NONNULL_END
#endif
