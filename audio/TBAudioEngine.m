#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <CoreAudio/CoreAudio.h>
#import <AudioToolbox/AudioToolbox.h>
#import <stdatomic.h>
#import <pthread.h>
#import <math.h>

#define STUDIO_UID             @"ThinkBookStudio_UID"
#define kTBStudioProp_RingBuf  'tbRB'
#define BYPASS_FILE            "/tmp/tb_audio_bypass"

// Lock-free stereo float ring buffer (power of 2 frames)
#define RING_FRAMES 16384
#define RING_MASK   (RING_FRAMES - 1)
#define TARGET_FILL 1024
#define HIGH_WATER  2560
#define LOW_WATER   384

static float gRingL[RING_FRAMES];
static float gRingR[RING_FRAMES];
static _Atomic uint32_t gWritePos = 0;
static _Atomic uint32_t gReadPos  = 0;

static _Atomic bool     gPullRunning = false;
static pthread_t        gPullThread;
static _Atomic uint32_t gPullFrames = 0;
static _Atomic float    gPeakIn     = 0.0f;
static _Atomic float    gPeakOut    = 0.0f;

static AudioDeviceID gStudioOutID  = kAudioObjectUnknown;
static AudioDeviceID gBuiltinOutID = kAudioObjectUnknown;
static AudioDeviceID gBuiltinMicID = kAudioObjectUnknown;

static AudioUnit gOutputAU = NULL;
static AudioUnit gEqAU     = NULL;
static AudioUnit gDynAU    = NULL;
static AudioUnit gLimAU    = NULL;
static AUGraph   gGraph    = NULL;

static BOOL gEngineRunning = NO;
static BOOL gBypassDSP     = NO;
static double gSampleRate  = 48000.0;
static dispatch_queue_t gControlQ = NULL;
static dispatch_source_t gIdleTimer = NULL;

static void logMsg(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    fprintf(stderr, "[TBAudioEngine] %s\n", s.UTF8String);
    fflush(stderr);
}

static NSString *deviceStringProp(AudioDeviceID dev, AudioObjectPropertySelector sel) {
    if (dev == kAudioObjectUnknown) return nil;
    AudioObjectPropertyAddress addr = { sel, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFStringRef str = NULL;
    UInt32 sz = sizeof(str);
    if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &sz, &str) == noErr && str) {
        return (__bridge_transfer NSString *)str;
    }
    return nil;
}

static UInt32 deviceUInt32Prop(AudioDeviceID dev, AudioObjectPropertySelector sel, AudioObjectPropertyScope scope) {
    if (dev == kAudioObjectUnknown) return 0;
    AudioObjectPropertyAddress addr = { sel, scope, kAudioObjectPropertyElementMain };
    UInt32 val = 0, sz = sizeof(val);
    AudioObjectGetPropertyData(dev, &addr, 0, NULL, &sz, &val);
    return val;
}

static BOOL deviceHasStreams(AudioDeviceID dev, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress addr = { kAudioDevicePropertyStreams, scope, kAudioObjectPropertyElementMain };
    UInt32 sz = 0;
    return AudioObjectGetPropertyDataSize(dev, &addr, 0, NULL, &sz) == noErr && sz > 0;
}

static AudioDeviceID getDefaultDevice(AudioObjectPropertySelector sel) {
    AudioObjectPropertyAddress addr = { sel, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioDeviceID dev = kAudioObjectUnknown;
    UInt32 sz = sizeof(dev);
    AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &sz, &dev);
    return dev;
}

static void setDefaultDevice(AudioObjectPropertySelector sel, AudioDeviceID dev) {
    if (dev == kAudioObjectUnknown) return;
    AudioObjectPropertyAddress addr = { sel, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    UInt32 sz = sizeof(dev);
    AudioObjectSetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, sz, &dev);
}

static AudioDeviceID findDeviceByUID(NSString *uid) {
    CFStringRef cfUID = (__bridge CFStringRef)uid;
    AudioDeviceID dev = kAudioObjectUnknown;
    AudioValueTranslation trans = { &cfUID, sizeof(cfUID), &dev, sizeof(dev) };
    AudioObjectPropertyAddress addr = { kAudioHardwarePropertyDeviceForUID, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    UInt32 sz = sizeof(trans);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &sz, &trans) == noErr) return dev;
    return kAudioObjectUnknown;
}

static void discoverDevices(void) {
    gStudioOutID  = findDeviceByUID(STUDIO_UID);
    gBuiltinOutID = kAudioObjectUnknown;
    gBuiltinMicID = kAudioObjectUnknown;

    AudioObjectPropertyAddress addr = { kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    UInt32 sz = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &addr, 0, NULL, &sz) != noErr || sz == 0) return;
    UInt32 count = sz / sizeof(AudioDeviceID);
    AudioDeviceID *devs = calloc(count, sizeof(AudioDeviceID));
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &sz, devs) != noErr) { free(devs); return; }

    for (UInt32 i = 0; i < count; i++) {
        AudioDeviceID d = devs[i];
        NSString *name = deviceStringProp(d, kAudioObjectPropertyName);
        UInt32 tr      = deviceUInt32Prop(d, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal);
        if (tr == kAudioDeviceTransportTypeBuiltIn) {
            if (deviceHasStreams(d, kAudioObjectPropertyScopeOutput) && gBuiltinOutID == kAudioObjectUnknown) {
                gBuiltinOutID = d;
            }
            if (deviceHasStreams(d, kAudioObjectPropertyScopeInput)) {
                if (name && ([name rangeOfString:@"Microphone" options:NSCaseInsensitiveSearch].location != NSNotFound)) {
                    gBuiltinMicID = d;
                } else if (gBuiltinMicID == kAudioObjectUnknown) {
                    gBuiltinMicID = d;
                }
            }
        }
    }
    free(devs);
    logMsg(@"Devices: StudioOut=%u BuiltinOut=%u BuiltinMic=%u", gStudioOutID, gBuiltinOutID, gBuiltinMicID);
}

// 1. Permanent AirPods / Bluetooth Hi-Fi Mic Lock
static void enforceMicLock(void) {
    if (gBuiltinMicID == kAudioObjectUnknown) return;
    AudioDeviceID curIn = getDefaultDevice(kAudioHardwarePropertyDefaultInputDevice);
    if (curIn == kAudioObjectUnknown || curIn == gBuiltinMicID) return;
    UInt32 tr = deviceUInt32Prop(curIn, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal);
    if (tr == kAudioDeviceTransportTypeBluetooth || tr == kAudioDeviceTransportTypeBluetoothLE) {
        NSString *name = deviceStringProp(curIn, kAudioObjectPropertyName);
        logMsg(@"MicLock: switching Default Input from '%@' -> Built-in Microphone", name);
        setDefaultDevice(kAudioHardwarePropertyDefaultInputDevice, gBuiltinMicID);
    }
}

// 2. Volume & Mute Sync: StudioOut -> BuiltinOut hardware DAC
static Float32 readVolume(AudioDeviceID dev) {
    Float32 vol = 0.5f;
    UInt32 sz = sizeof(vol);
    AudioObjectPropertyAddress a0 = { kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, 0 };
    if (AudioObjectHasProperty(dev, &a0) && AudioObjectGetPropertyData(dev, &a0, 0, NULL, &sz, &vol) == noErr) return vol;
    AudioObjectPropertyAddress a1 = { kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, 1 };
    if (AudioObjectHasProperty(dev, &a1) && AudioObjectGetPropertyData(dev, &a1, 0, NULL, &sz, &vol) == noErr) return vol;
    return vol;
}

static void writeVolume(AudioDeviceID dev, Float32 vol) {
    if (dev == kAudioObjectUnknown) return;
    if (vol < 0.0f) vol = 0.0f;
    if (vol > 1.0f) vol = 1.0f;
    UInt32 sz = sizeof(vol);
    Boolean settable = false;
    AudioObjectPropertyAddress a0 = { kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, 0 };
    if (AudioObjectHasProperty(dev, &a0) && AudioObjectIsPropertySettable(dev, &a0, &settable) == noErr && settable) {
        AudioObjectSetPropertyData(dev, &a0, 0, NULL, sz, &vol);
        return;
    }
    for (UInt32 ch = 1; ch <= 2; ch++) {
        AudioObjectPropertyAddress ac = { kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, ch };
        settable = false;
        if (AudioObjectHasProperty(dev, &ac) && AudioObjectIsPropertySettable(dev, &ac, &settable) == noErr && settable) {
            AudioObjectSetPropertyData(dev, &ac, 0, NULL, sz, &vol);
        }
    }
}

static UInt32 readMute(AudioDeviceID dev) {
    UInt32 m = 0, sz = sizeof(m);
    AudioObjectPropertyAddress a0 = { kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, 0 };
    if (AudioObjectHasProperty(dev, &a0) && AudioObjectGetPropertyData(dev, &a0, 0, NULL, &sz, &m) == noErr) return m;
    AudioObjectPropertyAddress a1 = { kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, 1 };
    if (AudioObjectHasProperty(dev, &a1) && AudioObjectGetPropertyData(dev, &a1, 0, NULL, &sz, &m) == noErr) return m;
    return 0;
}

static void writeMute(AudioDeviceID dev, UInt32 m) {
    if (dev == kAudioObjectUnknown) return;
    UInt32 sz = sizeof(m);
    Boolean settable = false;
    AudioObjectPropertyAddress a0 = { kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, 0 };
    if (AudioObjectHasProperty(dev, &a0) && AudioObjectIsPropertySettable(dev, &a0, &settable) == noErr && settable) {
        AudioObjectSetPropertyData(dev, &a0, 0, NULL, sz, &m);
        return;
    }
    for (UInt32 ch = 1; ch <= 2; ch++) {
        AudioObjectPropertyAddress ac = { kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, ch };
        settable = false;
        if (AudioObjectHasProperty(dev, &ac) && AudioObjectIsPropertySettable(dev, &ac, &settable) == noErr && settable) {
            AudioObjectSetPropertyData(dev, &ac, 0, NULL, sz, &m);
        }
    }
}

static void syncVolumeFromStudioToBuiltin(void) {
    if (gStudioOutID == kAudioObjectUnknown || gBuiltinOutID == kAudioObjectUnknown) return;
    writeVolume(gBuiltinOutID, readVolume(gStudioOutID));
    writeMute(gBuiltinOutID, readMute(gStudioOutID));
}

// 3. Auto-bypass DSP for wired 3.5mm headphones OR /tmp/tb_audio_bypass
static void updateBypassState(void) {
    BOOL bypass = (access(BYPASS_FILE, F_OK) == 0);
    if (!bypass && gBuiltinOutID != kAudioObjectUnknown) {
        UInt32 ds = deviceUInt32Prop(gBuiltinOutID, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput);
        if (ds != 0 && ds != 'ispk') bypass = YES;
    }
    gBypassDSP = bypass;
    UInt32 b = bypass ? 1 : 0;
    if (gEqAU)  AudioUnitSetProperty(gEqAU,  kAudioUnitProperty_BypassEffect, kAudioUnitScope_Global, 0, &b, sizeof(b));
    if (gDynAU) AudioUnitSetProperty(gDynAU, kAudioUnitProperty_BypassEffect, kAudioUnitScope_Global, 0, &b, sizeof(b));
    if (gLimAU) AudioUnitSetProperty(gLimAU, kAudioUnitProperty_BypassEffect, kAudioUnitScope_Global, 0, &b, sizeof(b));
    logMsg(@"DSP bypass = %s", bypass ? "ON (flat passthrough)" : "OFF (ThinkBook Studio EQ + Dynamics active)");
}

// 4. Zero-TCC Audio Pull Thread (pulls stereo floats from ThinkBookStudio.driver via 'tbRB' CFDataRef!)
static void *pullThreadMain(void *arg) {
    AudioDeviceID studio = gStudioOutID;
    AudioObjectPropertyAddress addr = { kTBStudioProp_RingBuf, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    while (atomic_load_explicit(&gPullRunning, memory_order_acquire)) {
        CFDataRef data = NULL;
        UInt32 sz = sizeof(data);
        OSStatus st = AudioObjectGetPropertyData(studio, &addr, 0, NULL, &sz, &data);
        if (st == noErr && data) {
            CFIndex bytes = CFDataGetLength(data);
            UInt32 nFrames = (UInt32)(bytes / (2 * sizeof(float)));
            if (nFrames > 0) {
                const float *src = (const float *)CFDataGetBytePtr(data);
                uint32_t w = atomic_load_explicit(&gWritePos, memory_order_relaxed);
                uint32_t r = atomic_load_explicit(&gReadPos, memory_order_acquire);
                uint32_t avail = (RING_FRAMES - 1) - (w - r);
                if (nFrames > avail) {
                    atomic_store_explicit(&gReadPos, w - TARGET_FILL, memory_order_release);
                }
                float pk = 0.0f;
                for (UInt32 i = 0; i < nFrames; i++) {
                    uint32_t idx = (w + i) & RING_MASK;
                    float l = src[i * 2];
                    float rS = src[i * 2 + 1];
                    gRingL[idx] = l;
                    gRingR[idx] = rS;
                    float a = fabsf(l);
                    if (a > pk) pk = a;
                }
                if (pk > atomic_load(&gPeakIn)) atomic_store(&gPeakIn, pk);
                atomic_fetch_add(&gPullFrames, nFrames);
                atomic_store_explicit(&gWritePos, w + nFrames, memory_order_release);
            }
            CFRelease(data);
        }
        usleep(4000); // 4ms (~192 frames @ 48 kHz)
    }
    return NULL;
}

static OSStatus outputPullCallback(void *inRefCon, AudioUnitRenderActionFlags *ioActionFlags,
                                   const AudioTimeStamp *inTimeStamp, UInt32 inBusNumber,
                                   UInt32 inNumberFrames, AudioBufferList *ioData) {
    float *outL = (float *)ioData->mBuffers[0].mData;
    float *outR = (ioData->mNumberBuffers > 1) ? (float *)ioData->mBuffers[1].mData : outL;

    uint32_t w = atomic_load_explicit(&gWritePos, memory_order_acquire);
    uint32_t r = atomic_load_explicit(&gReadPos, memory_order_relaxed);
    uint32_t fill = w - r;

    if (fill < inNumberFrames) {
        memset(outL, 0, inNumberFrames * sizeof(float));
        if (outR != outL) memset(outR, 0, inNumberFrames * sizeof(float));
        return noErr;
    }

    int32_t advance = (int32_t)inNumberFrames;
    if (fill > HIGH_WATER) advance += 1;
    else if (fill < LOW_WATER && fill > inNumberFrames) advance -= 1;

    float pk = 0.0f;
    for (UInt32 i = 0; i < inNumberFrames; i++) {
        uint32_t idx = (r + (i < (UInt32)advance ? i : (UInt32)(advance - 1))) & RING_MASK;
        float l = gRingL[idx];
        outL[i] = l;
        if (outR != outL) outR[i] = gRingR[idx];
        float a = fabsf(l);
        if (a > pk) pk = a;
    }
    if (pk > atomic_load(&gPeakOut)) atomic_store(&gPeakOut, pk);
    atomic_store_explicit(&gReadPos, r + (uint32_t)advance, memory_order_release);
    return noErr;
}

static void configureDSPParams(void) {
    UInt32 numBands = 6;
    AudioUnitSetProperty(gEqAU, kAUNBandEQProperty_NumberOfBands, kAudioUnitScope_Global, 0, &numBands, sizeof(numBands));

    struct { int type; float freq; float gain; float bw; } bands[6] = {
        { kAUNBandEQFilterType_2ndOrderButterworthHighPass, 95.0f,  0.0f, 0.7f },
        { kAUNBandEQFilterType_Parametric,                 150.0f,  5.5f, 1.1f },
        { kAUNBandEQFilterType_Parametric,                 350.0f, -2.5f, 0.9f },
        { kAUNBandEQFilterType_Parametric,                1200.0f,  1.5f, 1.2f },
        { kAUNBandEQFilterType_Parametric,                3600.0f,  3.5f, 1.1f },
        { kAUNBandEQFilterType_HighShelf,                 9500.0f,  4.0f, 0.7f },
    };
    for (UInt32 i = 0; i < 6; i++) {
        AudioUnitSetParameter(gEqAU, kAUNBandEQParam_BypassBand + i, kAudioUnitScope_Global, 0, 0.0f, 0);
        AudioUnitSetParameter(gEqAU, kAUNBandEQParam_FilterType + i, kAudioUnitScope_Global, 0, (Float32)bands[i].type, 0);
        AudioUnitSetParameter(gEqAU, kAUNBandEQParam_Frequency  + i, kAudioUnitScope_Global, 0, bands[i].freq, 0);
        AudioUnitSetParameter(gEqAU, kAUNBandEQParam_Gain       + i, kAudioUnitScope_Global, 0, bands[i].gain, 0);
        AudioUnitSetParameter(gEqAU, kAUNBandEQParam_Bandwidth  + i, kAudioUnitScope_Global, 0, bands[i].bw, 0);
    }
    AudioUnitSetParameter(gEqAU, kAUNBandEQParam_GlobalGain, kAudioUnitScope_Global, 0, 0.0f, 0);

    AudioUnitSetParameter(gDynAU, kDynamicsProcessorParam_Threshold,      kAudioUnitScope_Global, 0, -20.0f, 0);
    AudioUnitSetParameter(gDynAU, kDynamicsProcessorParam_HeadRoom,       kAudioUnitScope_Global, 0,  10.0f, 0);
    AudioUnitSetParameter(gDynAU, kDynamicsProcessorParam_ExpansionRatio, kAudioUnitScope_Global, 0,   2.0f, 0);
    AudioUnitSetParameter(gDynAU, kDynamicsProcessorParam_AttackTime,     kAudioUnitScope_Global, 0,   0.005f, 0);
    AudioUnitSetParameter(gDynAU, kDynamicsProcessorParam_ReleaseTime,    kAudioUnitScope_Global, 0,   0.080f, 0);
    AudioUnitSetParameter(gDynAU, kDynamicsProcessorParam_OverallGain,    kAudioUnitScope_Global, 0,   5.5f, 0);

    AudioUnitSetParameter(gLimAU, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.002f, 0);
    AudioUnitSetParameter(gLimAU, kLimiterParam_DecayTime,  kAudioUnitScope_Global, 0, 0.040f, 0);
    AudioUnitSetParameter(gLimAU, kLimiterParam_PreGain,    kAudioUnitScope_Global, 0, 0.0f,   0);
}

static void stopEngine(void) {
    if (!gEngineRunning) return;
    gEngineRunning = NO;
    if (atomic_exchange(&gPullRunning, false)) {
        pthread_join(gPullThread, NULL);
    }
    if (gGraph) {
        AUGraphStop(gGraph);
        AUGraphUninitialize(gGraph);
        DisposeAUGraph(gGraph);
        gGraph = NULL;
        gOutputAU = gEqAU = gDynAU = gLimAU = NULL;
    }
    logMsg(@"Audio DSP engine STOPPED | frames=%u peakIn=%.4f peakOut=%.4f vol=%.2f mute=%u",
           atomic_load(&gPullFrames), atomic_load(&gPeakIn), atomic_load(&gPeakOut),
           readVolume(gBuiltinOutID), readMute(gBuiltinOutID));
    atomic_store(&gWritePos, 0);
    atomic_store(&gReadPos, 0);
    atomic_store(&gPullFrames, 0);
    atomic_store(&gPeakIn, 0.0f);
    atomic_store(&gPeakOut, 0.0f);
}

static void matchSampleRates(void) {
    Float64 target = 48000.0;
    AudioObjectPropertyAddress srAddr = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    UInt32 sz = sizeof(target);
    if (gBuiltinOutID != kAudioObjectUnknown) {
        AudioObjectSetPropertyData(gBuiltinOutID, &srAddr, 0, NULL, sz, &target);
        AudioObjectGetPropertyData(gBuiltinOutID, &srAddr, 0, NULL, &sz, &target);
    }
    gSampleRate = (target > 8000.0) ? target : 48000.0;
    if (gStudioOutID != kAudioObjectUnknown) {
        AudioObjectSetPropertyData(gStudioOutID, &srAddr, 0, NULL, sizeof(gSampleRate), &gSampleRate);
    }
}

static void startEngine(void) {
    if (gEngineRunning) return;
    if (gStudioOutID == kAudioObjectUnknown || gBuiltinOutID == kAudioObjectUnknown) {
        discoverDevices();
        if (gStudioOutID == kAudioObjectUnknown || gBuiltinOutID == kAudioObjectUnknown) return;
    }

    matchSampleRates();
    syncVolumeFromStudioToBuiltin();
    atomic_store(&gWritePos, 0);
    atomic_store(&gReadPos, 0);
    atomic_store(&gPullFrames, 0);
    atomic_store(&gPeakIn, 0.0f);
    atomic_store(&gPeakOut, 0.0f);

    AudioStreamBasicDescription fmt = {0};
    fmt.mSampleRate       = gSampleRate;
    fmt.mFormatID         = kAudioFormatLinearPCM;
    fmt.mFormatFlags      = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved;
    fmt.mBytesPerPacket   = sizeof(float);
    fmt.mFramesPerPacket  = 1;
    fmt.mBytesPerFrame    = sizeof(float);
    fmt.mChannelsPerFrame = 2;
    fmt.mBitsPerChannel   = 32;

    if (NewAUGraph(&gGraph) != noErr) { stopEngine(); return; }
    AUNode eqNode, dynNode, limNode, outNode;
    AudioComponentDescription eqD  = { kAudioUnitType_Effect, kAudioUnitSubType_NBandEQ,           kAudioUnitManufacturer_Apple, 0, 0 };
    AudioComponentDescription dynD = { kAudioUnitType_Effect, kAudioUnitSubType_DynamicsProcessor, kAudioUnitManufacturer_Apple, 0, 0 };
    AudioComponentDescription limD = { kAudioUnitType_Effect, kAudioUnitSubType_PeakLimiter,       kAudioUnitManufacturer_Apple, 0, 0 };
    AudioComponentDescription halD = { kAudioUnitType_Output, kAudioUnitSubType_HALOutput,         kAudioUnitManufacturer_Apple, 0, 0 };

    AUGraphAddNode(gGraph, &eqD,  &eqNode);
    AUGraphAddNode(gGraph, &dynD, &dynNode);
    AUGraphAddNode(gGraph, &limD, &limNode);
    AUGraphAddNode(gGraph, &halD, &outNode);
    AUGraphOpen(gGraph);

    AUGraphNodeInfo(gGraph, eqNode,  NULL, &gEqAU);
    AUGraphNodeInfo(gGraph, dynNode, NULL, &gDynAU);
    AUGraphNodeInfo(gGraph, limNode, NULL, &gLimAU);
    AUGraphNodeInfo(gGraph, outNode, NULL, &gOutputAU);

    if (AudioUnitSetProperty(gOutputAU, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &gBuiltinOutID, sizeof(gBuiltinOutID)) != noErr) {
        logMsg(@"Failed setting output AUHAL device %u", gBuiltinOutID);
        stopEngine(); return;
    }

    UInt32 maxFrames = 4096;
    AudioUnit units[4] = { gEqAU, gDynAU, gLimAU, gOutputAU };
    for (int i = 0; i < 4; i++) {
        AudioUnitSetProperty(units[i], kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, sizeof(maxFrames));
        AudioUnitSetProperty(units[i], kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fmt, sizeof(fmt));
        if (i < 3) AudioUnitSetProperty(units[i], kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &fmt, sizeof(fmt));
    }

    AURenderCallbackStruct pullCB = { outputPullCallback, NULL };
    AUGraphSetNodeInputCallback(gGraph, eqNode, 0, &pullCB);
    AUGraphConnectNodeInput(gGraph, eqNode,  0, dynNode, 0);
    AUGraphConnectNodeInput(gGraph, dynNode, 0, limNode, 0);
    AUGraphConnectNodeInput(gGraph, limNode, 0, outNode, 0);

    if (AUGraphInitialize(gGraph) != noErr) {
        logMsg(@"Failed initializing DSP graph");
        stopEngine(); return;
    }

    configureDSPParams();
    updateBypassState();

    atomic_store(&gPullRunning, true);
    pthread_create(&gPullThread, NULL, pullThreadMain, NULL);

    if (AUGraphStart(gGraph) != noErr) {
        logMsg(@"Failed starting DSP graph");
        stopEngine(); return;
    }
    gEngineRunning = YES;
    logMsg(@"Audio DSP engine STARTED (%.0f Hz, zero-TCC tbRB bridge -> 6-band EQ + Dynamics + Limiter)", gSampleRate);
}

static void cancelIdleTimer(void) {
    if (gIdleTimer) { dispatch_source_cancel(gIdleTimer); gIdleTimer = NULL; }
}

static void evaluateRouting(void) {
    enforceMicLock();
    AudioDeviceID curOut = getDefaultDevice(kAudioHardwarePropertyDefaultOutputDevice);
    if (gStudioOutID != kAudioObjectUnknown && curOut == gBuiltinOutID) {
        logMsg(@"Default output fell back to Built-in Output -> promoting to ThinkBook Studio Speakers");
        setDefaultDevice(kAudioHardwarePropertyDefaultOutputDevice, gStudioOutID);
    }
    if (gStudioOutID == kAudioObjectUnknown) { stopEngine(); return; }

    UInt32 running = deviceUInt32Prop(gStudioOutID, kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal);
    if (running) {
        cancelIdleTimer();
        startEngine();
    } else if (gEngineRunning && !gIdleTimer) {
        gIdleTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gControlQ);
        dispatch_source_set_timer(gIdleTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER, 100 * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(gIdleTimer, ^{
            cancelIdleTimer();
            UInt32 still = deviceUInt32Prop(gStudioOutID, kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal);
            if (!still) stopEngine();
        });
        dispatch_resume(gIdleTimer);
    }
}

static OSStatus studioPropListener(AudioObjectID inObj, UInt32 inNum, const AudioObjectPropertyAddress inAddrs[], void *ctx) {
    for (UInt32 i = 0; i < inNum; i++) {
        AudioObjectPropertySelector s = inAddrs[i].mSelector;
        if (s == kAudioDevicePropertyVolumeScalar || s == kAudioDevicePropertyMute) {
            dispatch_async(gControlQ, ^{ syncVolumeFromStudioToBuiltin(); });
        } else if (s == kAudioDevicePropertyDeviceIsRunningSomewhere) {
            dispatch_async(gControlQ, ^{ evaluateRouting(); });
        }
    }
    return noErr;
}

static OSStatus builtinPropListener(AudioObjectID inObj, UInt32 inNum, const AudioObjectPropertyAddress inAddrs[], void *ctx) {
    dispatch_async(gControlQ, ^{ updateBypassState(); });
    return noErr;
}

static void attachDeviceListeners(void) {
    if (gStudioOutID != kAudioObjectUnknown) {
        AudioObjectPropertyAddress addrs[] = {
            { kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, 0 },
            { kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, 1 },
            { kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, 2 },
            { kAudioDevicePropertyMute,         kAudioObjectPropertyScopeOutput, 0 },
            { kAudioDevicePropertyMute,         kAudioObjectPropertyScopeOutput, 1 },
            { kAudioDevicePropertyMute,         kAudioObjectPropertyScopeOutput, 2 },
            { kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal, 0 },
        };
        for (size_t i = 0; i < sizeof(addrs)/sizeof(addrs[0]); i++) {
            AudioObjectAddPropertyListener(gStudioOutID, &addrs[i], studioPropListener, NULL);
        }
    }
    if (gBuiltinOutID != kAudioObjectUnknown) {
        AudioObjectPropertyAddress ds = { kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput, 0 };
        AudioObjectAddPropertyListener(gBuiltinOutID, &ds, builtinPropListener, NULL);
    }
}

static OSStatus systemPropListener(AudioObjectID inObj, UInt32 inNum, const AudioObjectPropertyAddress inAddrs[], void *ctx) {
    BOOL devsChanged = NO;
    for (UInt32 i = 0; i < inNum; i++) {
        if (inAddrs[i].mSelector == kAudioHardwarePropertyDevices) devsChanged = YES;
    }
    dispatch_async(gControlQ, ^{
        if (devsChanged) {
            discoverDevices();
            attachDeviceListeners();
        }
        evaluateRouting();
    });
    return noErr;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        gControlQ = dispatch_queue_create("org.thinkbook.audioengine", DISPATCH_QUEUE_SERIAL);
        signal(SIGUSR1, SIG_IGN);
        dispatch_source_t sig = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR1, 0, gControlQ);
        dispatch_source_set_event_handler(sig, ^{ updateBypassState(); });
        dispatch_resume(sig);

        [[[NSWorkspace sharedWorkspace] notificationCenter] addObserverForName:NSWorkspaceWillSleepNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
            dispatch_sync(gControlQ, ^{ cancelIdleTimer(); stopEngine(); });
        }];

        dispatch_async(gControlQ, ^{
            discoverDevices();
            if (gStudioOutID != kAudioObjectUnknown && gBuiltinOutID != kAudioObjectUnknown) {
                writeVolume(gStudioOutID, readVolume(gBuiltinOutID));
                writeMute(gStudioOutID, readMute(gBuiltinOutID));
            }
            attachDeviceListeners();

            AudioObjectPropertyAddress sysAddrs[] = {
                { kAudioHardwarePropertyDevices,              kAudioObjectPropertyScopeGlobal, 0 },
                { kAudioHardwarePropertyDefaultInputDevice,   kAudioObjectPropertyScopeGlobal, 0 },
                { kAudioHardwarePropertyDefaultOutputDevice,  kAudioObjectPropertyScopeGlobal, 0 },
            };
            for (size_t i = 0; i < 3; i++) {
                AudioObjectAddPropertyListener(kAudioObjectSystemObject, &sysAddrs[i], systemPropListener, NULL);
            }
            evaluateRouting();
        });

        [[NSRunLoop currentRunLoop] run];
    }
    return 0;
}
