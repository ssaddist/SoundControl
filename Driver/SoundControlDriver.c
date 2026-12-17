#include <CoreAudio/AudioServerPlugIn.h>
#include <mach/mach_time.h>
#include <os/lock.h>
#include <string.h>
#include <math.h>

enum {
    kObjPlugIn = kAudioObjectPlugInObject,
    kObjBus = 2,
    kObjBusStream = 3,
    kObjMic = 4,
    kObjMicStream = 5
};

#define kSampleRate 48000.0
#define kRingFrames 16384
#define kSlots 4
#define kBusChannels (kSlots * 2)
#define kMicChannels 2
#define kMaxClients 128
#define kMaxRules 128
#define kIDLen 256
#define kMapSelector 'scmp'

static const char *kBusUID = "SoundControlBus_UID";
static const char *kMicUID = "SoundControlMic_UID";

typedef struct { UInt32 id; char bundle[kIDLen]; SInt32 slot; } Client;
typedef struct { char bundle[kIDLen]; SInt32 slot; } Rule;

static AudioServerPlugInHostRef gHost = NULL;
static UInt32 gRefCount = 0;
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static UInt64 gAnchor = 0;
static Float64 gTicksPerFrame = 0;
static UInt32 gBusRunning = 0, gMicRunning = 0;
static Client gClients[kMaxClients];
static UInt32 gClientCount = 0;
static Rule gRules[kMaxRules];
static UInt32 gRuleCount = 0;
static float gRing[kRingFrames][kBusChannels];
static Float64 gTag[kRingFrames];

static CFStringRef cfstr(const char *s) { return CFStringCreateWithCString(NULL, s, kCFStringEncodingUTF8); }

static bool matches(const char *bundle, const char *rule) {
    size_t n = strlen(rule);
    return n > 0 && strncmp(bundle, rule, n) == 0 && (bundle[n] == 0 || bundle[n] == '.');
}

static SInt32 slotFor(const char *bundle) {
    SInt32 slot = 0; size_t best = 0;
    for (UInt32 i = 0; i < gRuleCount; i++) {
        size_t n = strlen(gRules[i].bundle);
        if (n > best && matches(bundle, gRules[i].bundle)) { best = n; slot = gRules[i].slot; }
    }
    return slot;
}

static void resolveClients(void) {
    for (UInt32 i = 0; i < gClientCount; i++) gClients[i].slot = slotFor(gClients[i].bundle);
}

static void readSlot(float *out, UInt32 frames, Float64 start, SInt32 slot) {
    for (UInt32 f = 0; f < frames; f++) {
        Float64 t = start + f;
        UInt32 idx = t < 0 ? 0 : (UInt32)((UInt64)t % kRingFrames);
        if (t >= 0 && slot >= 0 && slot < kSlots && gTag[idx] == t) {
            out[f * 2] = gRing[idx][slot * 2];
            out[f * 2 + 1] = gRing[idx][slot * 2 + 1];
        } else {
            out[f * 2] = out[f * 2 + 1] = 0;
        }
    }
}

static AudioStreamBasicDescription formatFor(AudioObjectID stream) {
    UInt32 ch = stream == kObjBusStream ? kBusChannels : kMicChannels;
    AudioStreamBasicDescription d = {0};
    d.mSampleRate = kSampleRate;
    d.mFormatID = kAudioFormatLinearPCM;
    d.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    d.mBytesPerPacket = d.mBytesPerFrame = 4 * ch;
    d.mFramesPerPacket = 1;
    d.mChannelsPerFrame = ch;
    d.mBitsPerChannel = 32;
    return d;
}

static CFDictionaryRef copyMapping(void) {
    CFMutableDictionaryRef dict = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    os_unfair_lock_lock(&gLock);
    for (UInt32 i = 0; i < gRuleCount; i++) {
        CFStringRef k = cfstr(gRules[i].bundle);
        CFNumberRef v = CFNumberCreate(NULL, kCFNumberSInt32Type, &gRules[i].slot);
        CFDictionarySetValue(dict, k, v);
        CFRelease(k); CFRelease(v);
    }
    os_unfair_lock_unlock(&gLock);
    return dict;
}

typedef struct { Rule *rules; UInt32 count; } RuleBuild;

static void addRule(const void *key, const void *value, void *ctx) {
    RuleBuild *b = ctx;
    if (b->count >= kMaxRules || CFGetTypeID(key) != CFStringGetTypeID() || CFGetTypeID(value) != CFNumberGetTypeID()) return;
    Rule *r = &b->rules[b->count];
    if (!CFStringGetCString(key, r->bundle, kIDLen, kCFStringEncodingUTF8)) return;
    CFNumberGetValue(value, kCFNumberSInt32Type, &r->slot);
    if (r->slot < -1 || r->slot >= kSlots) return;
    b->count++;
}

static OSStatus setMapping(CFPropertyListRef plist) {
    if (!plist || CFGetTypeID(plist) != CFDictionaryGetTypeID()) return kAudioHardwareIllegalOperationError;
    static Rule fresh[kMaxRules];
    RuleBuild b = { fresh, 0 };
    CFDictionaryApplyFunction(plist, addRule, &b);
    os_unfair_lock_lock(&gLock);
    memcpy(gRules, fresh, sizeof(Rule) * b.count);
    gRuleCount = b.count;
    resolveClients();
    os_unfair_lock_unlock(&gLock);
    return noErr;
}

#define PUT(type, value) do { \
    if (outSize) *outSize = sizeof(type); \
    if (out) { if (inSize < sizeof(type)) return kAudioHardwareBadPropertySizeError; *(type *)out = (value); } \
    return noErr; } while (0)

#define PUT_IDS(list, n) do { \
    UInt32 _n = (n); \
    if (out) { _n = inSize / sizeof(AudioObjectID) < _n ? inSize / (UInt32)sizeof(AudioObjectID) : _n; \
        for (UInt32 _i = 0; _i < _n; _i++) ((AudioObjectID *)out)[_i] = (list)[_i]; } \
    if (outSize) *outSize = _n * (UInt32)sizeof(AudioObjectID); \
    return noErr; } while (0)

static OSStatus plugInProp(const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 inSize, UInt32 *outSize, void *out) {
    static const AudioObjectID devices[] = { kObjBus, kObjMic };
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: PUT(AudioClassID, kAudioObjectClassID);
    case kAudioObjectPropertyClass: PUT(AudioClassID, kAudioPlugInClassID);
    case kAudioObjectPropertyOwner: PUT(AudioObjectID, kAudioObjectUnknown);
    case kAudioObjectPropertyManufacturer: PUT(CFStringRef, cfstr("Sound Control"));
    case kAudioObjectPropertyOwnedObjects:
    case kAudioPlugInPropertyDeviceList: PUT_IDS(devices, 2);
    case kAudioPlugInPropertyBoxList: PUT_IDS(devices, 0);
    case kAudioPlugInPropertyTranslateUIDToBox: PUT(AudioObjectID, kAudioObjectUnknown);
    case kAudioPlugInPropertyTranslateUIDToDevice: {
        AudioObjectID found = kAudioObjectUnknown;
        if (out && qSize == sizeof(CFStringRef) && q) {
            CFStringRef uid = *(CFStringRef *)q, bus = cfstr(kBusUID), mic = cfstr(kMicUID);
            if (CFStringCompare(uid, bus, 0) == kCFCompareEqualTo) found = kObjBus;
            if (CFStringCompare(uid, mic, 0) == kCFCompareEqualTo) found = kObjMic;
            CFRelease(bus); CFRelease(mic);
        }
        PUT(AudioObjectID, found);
    }
    case kAudioPlugInPropertyResourceBundle: PUT(CFStringRef, cfstr(""));
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus deviceProp(AudioObjectID dev, const AudioObjectPropertyAddress *a, UInt32 inSize, UInt32 *outSize, void *out) {
    bool mic = dev == kObjMic;
    AudioObjectID stream = mic ? kObjMicStream : kObjBusStream;
    UInt32 channels = mic ? kMicChannels : kBusChannels;
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: PUT(AudioClassID, kAudioObjectClassID);
    case kAudioObjectPropertyClass: PUT(AudioClassID, kAudioDeviceClassID);
    case kAudioObjectPropertyOwner: PUT(AudioObjectID, kObjPlugIn);
    case kAudioObjectPropertyName: PUT(CFStringRef, cfstr(mic ? "Sound Control Mic" : "Sound Control Bus"));
    case kAudioObjectPropertyManufacturer: PUT(CFStringRef, cfstr("Sound Control"));
    case kAudioObjectPropertyOwnedObjects: PUT_IDS(&stream, 1);
    case kAudioDevicePropertyDeviceUID: PUT(CFStringRef, cfstr(mic ? kMicUID : kBusUID));
    case kAudioDevicePropertyModelUID: PUT(CFStringRef, cfstr("SoundControl_Model"));
    case kAudioDevicePropertyTransportType: PUT(UInt32, kAudioDeviceTransportTypeVirtual);
    case kAudioDevicePropertyRelatedDevices: PUT_IDS(&dev, 1);
    case kAudioDevicePropertyClockDomain: PUT(UInt32, 0);
    case kAudioDevicePropertyDeviceIsAlive: PUT(UInt32, 1);
    case kAudioDevicePropertyDeviceIsRunning: PUT(UInt32, (mic ? gMicRunning : gBusRunning) > 0);
    case kAudioDevicePropertyDeviceCanBeDefaultDevice: PUT(UInt32, mic && a->mScope == kAudioObjectPropertyScopeInput);
    case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice: PUT(UInt32, 0);
    case kAudioDevicePropertyLatency: PUT(UInt32, 0);
    case kAudioDevicePropertySafetyOffset: PUT(UInt32, 0);
    case kAudioDevicePropertyStreams: {
        bool match = a->mScope == kAudioObjectPropertyScopeGlobal
            || (mic && a->mScope == kAudioObjectPropertyScopeInput)
            || (!mic && a->mScope == kAudioObjectPropertyScopeOutput);
        PUT_IDS(&stream, match ? 1 : 0);
    }
    case kAudioObjectPropertyControlList: PUT_IDS(&stream, 0);
    case kAudioDevicePropertyNominalSampleRate: PUT(Float64, kSampleRate);
    case kAudioDevicePropertyAvailableNominalSampleRates: PUT(AudioValueRange, ((AudioValueRange){ kSampleRate, kSampleRate }));
    case kAudioDevicePropertyIsHidden: PUT(UInt32, !mic);
    case kAudioDevicePropertyZeroTimeStampPeriod: PUT(UInt32, kRingFrames);
    case kAudioDevicePropertyClockIsStable: PUT(UInt32, 1);
    case kAudioDevicePropertyPreferredChannelsForStereo: {
        UInt32 pair[2] = { 1, 2 };
        if (outSize) *outSize = sizeof(pair);
        if (out) { if (inSize < sizeof(pair)) return kAudioHardwareBadPropertySizeError; memcpy(out, pair, sizeof(pair)); }
        return noErr;
    }
    case kAudioDevicePropertyPreferredChannelLayout: {
        UInt32 size = (UInt32)(offsetof(AudioChannelLayout, mChannelDescriptions) + channels * sizeof(AudioChannelDescription));
        if (outSize) *outSize = size;
        if (out) {
            if (inSize < size) return kAudioHardwareBadPropertySizeError;
            AudioChannelLayout *l = out;
            memset(l, 0, size);
            l->mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions;
            l->mNumberChannelDescriptions = channels;
            for (UInt32 i = 0; i < channels; i++) l->mChannelDescriptions[i].mChannelLabel = i % 2 ? kAudioChannelLabel_Right : kAudioChannelLabel_Left;
        }
        return noErr;
    }
    case kAudioObjectPropertyCustomPropertyInfoList: {
        AudioServerPlugInCustomPropertyInfo info = { kMapSelector, kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone };
        UInt32 n = mic ? 1 : 0;
        if (outSize) *outSize = n * (UInt32)sizeof(info);
        if (out && n) { if (inSize < sizeof(info)) return kAudioHardwareBadPropertySizeError; memcpy(out, &info, sizeof(info)); }
        return noErr;
    }
    case kMapSelector:
        if (!mic) break;
        PUT(CFPropertyListRef, out ? copyMapping() : NULL);
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus streamProp(AudioObjectID stream, const AudioObjectPropertyAddress *a, UInt32 inSize, UInt32 *outSize, void *out) {
    bool mic = stream == kObjMicStream;
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: PUT(AudioClassID, kAudioObjectClassID);
    case kAudioObjectPropertyClass: PUT(AudioClassID, kAudioStreamClassID);
    case kAudioObjectPropertyOwner: PUT(AudioObjectID, mic ? kObjMic : kObjBus);
    case kAudioObjectPropertyOwnedObjects: PUT_IDS(&stream, 0);
    case kAudioStreamPropertyIsActive: PUT(UInt32, 1);
    case kAudioStreamPropertyDirection: PUT(UInt32, mic ? 1 : 0);
    case kAudioStreamPropertyTerminalType: PUT(UInt32, mic ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeLine);
    case kAudioStreamPropertyStartingChannel: PUT(UInt32, 1);
    case kAudioStreamPropertyLatency: PUT(UInt32, 0);
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat: PUT(AudioStreamBasicDescription, formatFor(stream));
    case kAudioStreamPropertyAvailableVirtualFormats:
    case kAudioStreamPropertyAvailablePhysicalFormats:
        PUT(AudioStreamRangedDescription, ((AudioStreamRangedDescription){ formatFor(stream), { kSampleRate, kSampleRate } }));
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus prop(AudioObjectID obj, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 inSize, UInt32 *outSize, void *out) {
    if (!a) return kAudioHardwareIllegalOperationError;
    switch (obj) {
    case kObjPlugIn: return plugInProp(a, qSize, q, inSize, outSize, out);
    case kObjBus: case kObjMic: return deviceProp(obj, a, inSize, outSize, out);
    case kObjBusStream: case kObjMicStream: return streamProp(obj, a, inSize, outSize, out);
    }
    return kAudioHardwareBadObjectError;
}

static HRESULT QueryInterface(void *self, REFIID iid, LPVOID *out);
static ULONG AddRef(void *self) { return ++gRefCount; }
static ULONG Release(void *self) { return gRefCount ? --gRefCount : 0; }

static OSStatus Initialize(AudioServerPlugInDriverRef d, AudioServerPlugInHostRef host) {
    gHost = host;
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    gTicksPerFrame = ((Float64)tb.denom / tb.numer) * 1e9 / kSampleRate;
    gAnchor = mach_absolute_time();
    for (UInt32 i = 0; i < kRingFrames; i++) gTag[i] = -1;
    return noErr;
}

static OSStatus CreateDevice(AudioServerPlugInDriverRef d, CFDictionaryRef desc, const AudioServerPlugInClientInfo *c, AudioObjectID *out) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus DestroyDevice(AudioServerPlugInDriverRef d, AudioObjectID dev) { return kAudioHardwareUnsupportedOperationError; }

static OSStatus AddDeviceClient(AudioServerPlugInDriverRef d, AudioObjectID dev, const AudioServerPlugInClientInfo *info) {
    if (dev != kObjMic || !info) return noErr;
    os_unfair_lock_lock(&gLock);
    if (gClientCount < kMaxClients) {
        Client *c = &gClients[gClientCount++];
        c->id = info->mClientID;
        c->bundle[0] = 0;
        if (info->mBundleID) CFStringGetCString(info->mBundleID, c->bundle, kIDLen, kCFStringEncodingUTF8);
        c->slot = slotFor(c->bundle);
    }
    os_unfair_lock_unlock(&gLock);
    return noErr;
}

static OSStatus RemoveDeviceClient(AudioServerPlugInDriverRef d, AudioObjectID dev, const AudioServerPlugInClientInfo *info) {
    if (dev != kObjMic || !info) return noErr;
    os_unfair_lock_lock(&gLock);
    for (UInt32 i = 0; i < gClientCount; i++) {
        if (gClients[i].id == info->mClientID) { gClients[i] = gClients[--gClientCount]; break; }
    }
    os_unfair_lock_unlock(&gLock);
    return noErr;
}

static OSStatus PerformConfigChange(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt64 action, void *info) { return noErr; }
static OSStatus AbortConfigChange(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt64 action, void *info) { return noErr; }

static Boolean HasProperty(AudioServerPlugInDriverRef d, AudioObjectID obj, pid_t pid, const AudioObjectPropertyAddress *a) {
    UInt32 size = 0;
    return prop(obj, a, 0, NULL, 0, &size, NULL) == noErr;
}

static OSStatus IsPropertySettable(AudioServerPlugInDriverRef d, AudioObjectID obj, pid_t pid, const AudioObjectPropertyAddress *a, Boolean *out) {
    UInt32 size = 0;
    OSStatus err = prop(obj, a, 0, NULL, 0, &size, NULL);
    if (err) return err;
    *out = obj == kObjMic && a->mSelector == kMapSelector;
    return noErr;
}

static OSStatus GetPropertyDataSize(AudioServerPlugInDriverRef d, AudioObjectID obj, pid_t pid, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 *outSize) {
    return prop(obj, a, qSize, q, 0, outSize, NULL);
}

static OSStatus GetPropertyData(AudioServerPlugInDriverRef d, AudioObjectID obj, pid_t pid, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 inSize, UInt32 *outSize, void *out) {
    return prop(obj, a, qSize, q, inSize, outSize, out);
}

static OSStatus SetPropertyData(AudioServerPlugInDriverRef d, AudioObjectID obj, pid_t pid, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 inSize, const void *data) {
    if (obj != kObjMic || !a || a->mSelector != kMapSelector) return kAudioHardwareUnknownPropertyError;
    if (inSize < sizeof(CFPropertyListRef) || !data) return kAudioHardwareBadPropertySizeError;
    OSStatus err = setMapping(*(CFPropertyListRef *)data);
    if (!err && gHost) {
        AudioObjectPropertyAddress changed = { kMapSelector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        gHost->PropertiesChanged(gHost, kObjMic, 1, &changed);
    }
    return err;
}

static OSStatus StartIO(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt32 client) {
    os_unfair_lock_lock(&gLock);
    if (dev == kObjMic) gMicRunning++; else gBusRunning++;
    os_unfair_lock_unlock(&gLock);
    return noErr;
}

static OSStatus StopIO(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt32 client) {
    os_unfair_lock_lock(&gLock);
    UInt32 *count = dev == kObjMic ? &gMicRunning : &gBusRunning;
    if (*count) (*count)--;
    os_unfair_lock_unlock(&gLock);
    return noErr;
}

static OSStatus GetZeroTimeStamp(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt32 client, Float64 *sampleTime, UInt64 *hostTime, UInt64 *seed) {
    Float64 periodTicks = gTicksPerFrame * kRingFrames;
    UInt64 periods = (UInt64)((Float64)(mach_absolute_time() - gAnchor) / periodTicks);
    *sampleTime = (Float64)periods * kRingFrames;
    *hostTime = gAnchor + (UInt64)(periods * periodTicks);
    *seed = 1;
    return noErr;
}

static OSStatus WillDoIOOperation(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt32 client, UInt32 op, Boolean *will, Boolean *inPlace) {
    bool yes = dev == kObjMic
        ? (op == kAudioServerPlugInIOOperationReadInput || op == kAudioServerPlugInIOOperationProcessInput)
        : op == kAudioServerPlugInIOOperationWriteMix;
    if (will) *will = yes;
    if (inPlace) *inPlace = true;
    return noErr;
}

static OSStatus BeginIOOperation(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt32 client, UInt32 op, UInt32 frames, const AudioServerPlugInIOCycleInfo *cycle) { return noErr; }
static OSStatus EndIOOperation(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt32 client, UInt32 op, UInt32 frames, const AudioServerPlugInIOCycleInfo *cycle) { return noErr; }

static OSStatus DoIOOperation(AudioServerPlugInDriverRef d, AudioObjectID dev, AudioObjectID stream, UInt32 client, UInt32 op, UInt32 frames, const AudioServerPlugInIOCycleInfo *cycle, void *main, void *secondary) {
    if (!main || !cycle) return noErr;
    if (dev == kObjBus && op == kAudioServerPlugInIOOperationWriteMix) {
        const float *in = main;
        Float64 start = cycle->mOutputTime.mSampleTime;
        for (UInt32 f = 0; f < frames; f++) {
            if (start + f < 0) continue;
            UInt32 idx = (UInt32)((UInt64)(start + f) % kRingFrames);
            memcpy(gRing[idx], in + f * kBusChannels, sizeof(float) * kBusChannels);
            gTag[idx] = start + f;
        }
    } else if (dev == kObjMic && op == kAudioServerPlugInIOOperationReadInput) {
        readSlot(main, frames, cycle->mInputTime.mSampleTime, 0);
    } else if (dev == kObjMic && op == kAudioServerPlugInIOOperationProcessInput) {
        SInt32 slot = 0;
        os_unfair_lock_lock(&gLock);
        for (UInt32 i = 0; i < gClientCount; i++) if (gClients[i].id == client) { slot = gClients[i].slot; break; }
        os_unfair_lock_unlock(&gLock);
        if (slot != 0) readSlot(main, frames, cycle->mInputTime.mSampleTime, slot);
    }
    return noErr;
}

static AudioServerPlugInDriverInterface gInterface = {
    NULL, QueryInterface, AddRef, Release, Initialize, CreateDevice, DestroyDevice,
    AddDeviceClient, RemoveDeviceClient, PerformConfigChange, AbortConfigChange,
    HasProperty, IsPropertySettable, GetPropertyDataSize, GetPropertyData, SetPropertyData,
    StartIO, StopIO, GetZeroTimeStamp, WillDoIOOperation, BeginIOOperation, DoIOOperation, EndIOOperation
};
static AudioServerPlugInDriverInterface *gInterfacePtr = &gInterface;
static AudioServerPlugInDriverRef gDriverRef = &gInterfacePtr;

static HRESULT QueryInterface(void *self, REFIID iid, LPVOID *out) {
    CFUUIDRef requested = CFUUIDCreateFromUUIDBytes(NULL, iid);
    bool ok = CFEqual(requested, IUnknownUUID) || CFEqual(requested, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(requested);
    if (!ok) { *out = NULL; return E_NOINTERFACE; }
    gRefCount++;
    *out = gDriverRef;
    return S_OK;
}

void *SoundControl_Create(CFAllocatorRef alloc, CFUUIDRef type) {
    return CFEqual(type, kAudioServerPlugInTypeUUID) ? gDriverRef : NULL;
}
