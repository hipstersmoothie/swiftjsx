#import "SwiftJSXAudioGuard.h"

BOOL swiftjsx_audio_play(AVAudioPlayerNode *player) {
    @try {
        [player play];
        return YES;
    } @catch (NSException *exception) {
        NSLog(@"[swiftjsx] audio player didn't start: %@", exception.reason);
        return NO;
    }
}

BOOL swiftjsx_audio_install_tap(AVAudioNode *node, AVAudioFrameCount bufferSize, AVAudioFormat *format,
                                AVAudioNodeTapBlock block) {
    @try {
        [node installTapOnBus:0 bufferSize:bufferSize format:format block:block];
        return YES;
    } @catch (NSException *exception) {
        NSLog(@"[swiftjsx] microphone tap didn't start: %@", exception.reason);
        return NO;
    }
}
