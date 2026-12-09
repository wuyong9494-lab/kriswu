#import <Foundation/Foundation.h>

// Official Apple App Store-compliant Unity-as-a-Library (UAAL) C->Foundation bridge.
// Compiled directly inside UnityFramework.framework so IL2CPP `[DllImport("__Internal")]`
// links cleanly with zero undefined symbols, forwarding live combat HUD, haptics,
// 37-cue Foley audio events, and lifecycle events to the SwiftUI host via NSNotificationCenter.

extern "C" {

void BladeRiftUnity_OnBridgeReady(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
            postNotificationName:@"BladeRiftUnity.OnBridgeReady"
                          object:nil];
    });
}

void BladeRiftUnity_OnLaunchAck(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
            postNotificationName:@"BladeRiftUnity.OnLaunchAck"
                          object:nil];
    });
}

void BladeRiftUnity_OnHudSnapshot(const char* json) {
    if (json == NULL) {
        return;
    }
    NSString* payload = [NSString stringWithUTF8String:json];
    if (payload == nil) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
            postNotificationName:@"BladeRiftUnity.OnHudSnapshot"
                          object:nil
                        userInfo:@{ @"json": payload }];
    });
}

void BladeRiftUnity_OnHapticEvent(int style, float intensity) {
    NSDictionary* info = @{ @"style": @(style), @"intensity": @(intensity) };
    if ([NSThread isMainThread]) {
        [[NSNotificationCenter defaultCenter]
            postNotificationName:@"BladeRiftUnity.OnHapticEvent"
                          object:nil
                        userInfo:info];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter]
                postNotificationName:@"BladeRiftUnity.OnHapticEvent"
                              object:nil
                            userInfo:info];
        });
    }
}

void BladeRiftUnity_OnSoundEvent(const char* cueRaw, float volume, float pan) {
    if (cueRaw == NULL) {
        return;
    }
    NSString* cue = [NSString stringWithUTF8String:cueRaw];
    if (cue == nil) {
        return;
    }
    NSDictionary* info = @{ @"cue": cue, @"volume": @(volume), @"pan": @(pan) };
    if ([NSThread isMainThread]) {
        [[NSNotificationCenter defaultCenter]
            postNotificationName:@"BladeRiftUnity.OnSoundEvent"
                          object:nil
                        userInfo:info];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter]
                postNotificationName:@"BladeRiftUnity.OnSoundEvent"
                              object:nil
                            userInfo:info];
        });
    }
}

void BladeRiftUnity_OnMatchFinished(int winnerIndex) {
    NSNumber* winnerNum = @(winnerIndex);
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
            postNotificationName:@"BladeRiftUnity.OnMatchFinished"
                          object:nil
                        userInfo:@{ @"winnerIndex": winnerNum }];
    });
}

}
