// The raw Audio Unit (v2) API: the subset of Apple's AudioToolbox, AudioUnit, CoreAudio and CoreFoundation C APIs
// that an Audio Unit plugin and a test host need, under Apple's own names.
//
// Written by hand from Apple's public documentation, not generated: the headers come only with Apple's SDKs, whose
// license doesn't allow them to be redistributed here. tools/layout.jai checks every declaration below against the real
// headers on a Mac (see MAINTAINING.md); keep this file in its plain form, one declaration or struct field per line, which
// that tool reads: it stops at a line it can't check. A type marked `// in C: ...` has no name there, since it's an
// anonymous part of another type, and the note says where it is.
//
// Types and constants compile everywhere; the procedures exist only on macOS.

OSStatus :: s32;
OSType :: u32;
Boolean :: u8;
AudioUnit :: *void;                 // AudioComponentInstance: an opaque ComponentInstanceRecord pointer
AudioComponent :: *void;
AudioComponentInstance :: *void;
AudioUnitPropertyID :: u32;
AudioUnitScope :: u32;
AudioUnitElement :: u32;
AudioUnitParameterID :: u32;
AudioUnitParameterValue :: float32;
AudioUnitRenderActionFlags :: u32;
AudioUnitParameterUnit :: u32;
AUParameterEventType :: u32;
MusicDeviceInstrumentID :: u32;
MusicDeviceGroupID :: u32;
NoteInstanceID :: u32;
CFTypeRef :: *void;
CFURLRef :: *void;
CFStringRef :: *void;
CFDictionaryRef :: *void;
CFMutableDictionaryRef :: *void;
CFDataRef :: *void;
CFArrayRef :: *void;
CFNumberRef :: *void;
CFAllocatorRef :: *void;
CFPropertyListRef :: *void;
CFIndex :: s64;
CFTypeID :: u64;
CFStringEncoding :: u32;
CFNumberType :: s64;

AudioComponentDescription :: struct {
    componentType: OSType;
    componentSubType: OSType;
    componentManufacturer: OSType;
    componentFlags: u32;
    componentFlagsMask: u32;
}

AudioStreamBasicDescription :: struct {
    mSampleRate: float64;
    mFormatID: u32;
    mFormatFlags: u32;
    mBytesPerPacket: u32;
    mFramesPerPacket: u32;
    mBytesPerFrame: u32;
    mChannelsPerFrame: u32;
    mBitsPerChannel: u32;
    mReserved: u32;
}

AudioBuffer :: struct {
    mNumberChannels: u32;
    mDataByteSize: u32;
    mData: *void;
}

// One buffer is declared, as in C; a list of n buffers is n - 1 AudioBuffers longer.
AudioBufferList :: struct {
    mNumberBuffers: u32;
    mBuffers: [1] AudioBuffer;
}

SMPTETime :: struct {
    mSubframes: s16;
    mSubframeDivisor: s16;
    mCounter: u32;
    mType: u32;
    mFlags: u32;
    mHours: s16;
    mMinutes: s16;
    mSeconds: s16;
    mFrames: s16;
}

AudioTimeStamp :: struct {
    mSampleTime: float64;
    mHostTime: u64;
    mRateScalar: float64;
    mWordClockTime: u64;
    mSMPTETime: SMPTETime;
    mFlags: u32;
    mReserved: u32;
}

AURenderCallback :: #type (inRefCon: *void, ioActionFlags: *AudioUnitRenderActionFlags, inTimeStamp: *AudioTimeStamp, inBusNumber: u32, inNumberFrames: u32, ioData: *AudioBufferList) -> OSStatus #c_call;
AudioUnitPropertyListenerProc :: #type (inRefCon: *void, inUnit: AudioUnit, inID: AudioUnitPropertyID, inScope: AudioUnitScope, inElement: AudioUnitElement) #c_call;
AudioComponentFactoryFunction :: #type (inDesc: *AudioComponentDescription) -> *AudioComponentPlugInInterface #c_call;
AudioComponentMethod :: *void;      // a procedure whose type depends on the selector

AURenderCallbackStruct :: struct {
    inputProc: AURenderCallback;
    inputProcRefCon: *void;
}

AudioUnitConnection :: struct {
    sourceAudioUnit: AudioUnit;
    sourceOutputNumber: u32;
    destInputNumber: u32;
}

AUChannelInfo :: struct {
    inChannels: s16;
    outChannels: s16;
}

AUPreset :: struct {
    presetNumber: s32;
    presetName: CFStringRef;
}

AudioUnitParameterInfo :: struct {
    name: [52] u8;
    unitName: CFStringRef;
    clumpID: u32;
    cfNameString: CFStringRef;
    unit: AudioUnitParameterUnit;
    minValue: AudioUnitParameterValue;
    maxValue: AudioUnitParameterValue;
    defaultValue: AudioUnitParameterValue;
    flags: u32;                                 // kAudioUnitParameterFlag_...; Apple names the type AudioUnitParameterOptions
}

AudioUnitParameterStringFromValue :: struct {
    inParamID: AudioUnitParameterID;
    inValue: *AudioUnitParameterValue;
    outString: CFStringRef;
}

AudioUnitParameterValueFromString :: struct {
    inParamID: AudioUnitParameterID;
    inString: CFStringRef;
    outValue: AudioUnitParameterValue;
}

AudioUnitParameterEvent_Ramp :: struct {   // in C: AudioUnitParameterEvent.eventValues.ramp
    startBufferOffset: s32;
    durationInFrames: u32;
    startValue: AudioUnitParameterValue;
    endValue: AudioUnitParameterValue;
}

AudioUnitParameterEvent_Immediate :: struct {   // in C: AudioUnitParameterEvent.eventValues.immediate
    bufferOffset: u32;
    value: AudioUnitParameterValue;
}

AudioUnitParameterEvent_Values :: union {   // in C: AudioUnitParameterEvent.eventValues
    ramp: AudioUnitParameterEvent_Ramp;
    immediate: AudioUnitParameterEvent_Immediate;
}

AudioUnitParameterEvent :: struct {
    scope: AudioUnitScope;
    element: AudioUnitElement;
    parameter: AudioUnitParameterID;
    eventType: AUParameterEventType;
    eventValues: AudioUnitParameterEvent_Values;
}

// Where a host's timeline is, which a unit asks from its render call, through the host's HostCallbackInfo. Beats are
// quarter notes. A host may leave any of them null, and one that returns an error has no answer now.
HostCallback_GetBeatAndTempo :: #type (inHostUserData: *void, outCurrentBeat: *float64, outCurrentTempo: *float64) -> OSStatus #c_call;
HostCallback_GetMusicalTimeLocation :: #type (inHostUserData: *void, outDeltaSampleOffsetToNextBeat: *u32, outTimeSig_Numerator: *float32, outTimeSig_Denominator: *u32, outCurrentMeasureDownBeat: *float64) -> OSStatus #c_call;
HostCallback_GetTransportState :: #type (inHostUserData: *void, outIsPlaying: *Boolean, outTransportStateChanged: *Boolean, outCurrentSampleInTimeLine: *float64, outIsCycling: *Boolean, outCycleStartBeat: *float64, outCycleEndBeat: *float64) -> OSStatus #c_call;
HostCallback_GetTransportState2 :: #type (inHostUserData: *void, outIsPlaying: *Boolean, outIsRecording: *Boolean, outTransportStateChanged: *Boolean, outCurrentSampleInTimeLine: *float64, outIsCycling: *Boolean, outCycleStartBeat: *float64, outCycleEndBeat: *float64) -> OSStatus #c_call;

HostCallbackInfo :: struct {
    hostUserData: *void;
    beatAndTempoProc: HostCallback_GetBeatAndTempo;
    musicalTimeLocationProc: HostCallback_GetMusicalTimeLocation;
    transportStateProc: HostCallback_GetTransportState;
    transportStateProc2: HostCallback_GetTransportState2;
}

AudioUnitParameter :: struct {
    mAudioUnit: AudioUnit;
    mParameterID: AudioUnitParameterID;
    mScope: AudioUnitScope;
    mElement: AudioUnitElement;
}

AudioUnitProperty :: struct {
    mAudioUnit: AudioUnit;
    mPropertyID: AudioUnitPropertyID;
    mScope: AudioUnitScope;
    mElement: AudioUnitElement;
}

AudioUnitEvent_Argument :: union {   // in C: AudioUnitEvent.mArgument
    mParameter: AudioUnitParameter;
    mProperty: AudioUnitProperty;
}

AudioUnitEvent :: struct {
    mEventType: u32;
    mArgument: AudioUnitEvent_Argument;
}

AudioUnitCocoaViewInfo :: struct {
    mCocoaAUViewBundleLocation: CFURLRef;
    mCocoaAUViewClass: [1] CFStringRef;
}

AudioComponentPlugInInterface :: struct {
    Open: (self: *void, mInstance: AudioComponentInstance) -> OSStatus #c_call;
    Close: (self: *void) -> OSStatus #c_call;
    Lookup: (selector: s16) -> AudioComponentMethod #c_call;
    reserved: *void;
}

// Scopes
kAudioUnitScope_Global :: 0;
kAudioUnitScope_Input :: 1;
kAudioUnitScope_Output :: 2;

// Selectors a component's Lookup is asked for
kAudioUnitInitializeSelect :: 0x0001;
kAudioUnitUninitializeSelect :: 0x0002;
kAudioUnitGetPropertyInfoSelect :: 0x0003;
kAudioUnitGetPropertySelect :: 0x0004;
kAudioUnitSetPropertySelect :: 0x0005;
kAudioUnitGetParameterSelect :: 0x0006;
kAudioUnitSetParameterSelect :: 0x0007;
kAudioUnitResetSelect :: 0x0009;
kAudioUnitAddPropertyListenerSelect :: 0x000A;
kAudioUnitRemovePropertyListenerSelect :: 0x000B;
kAudioUnitAddRenderNotifySelect :: 0x000F;
kAudioUnitRemoveRenderNotifySelect :: 0x0010;
kAudioUnitRenderSelect :: 0x000E;
kAudioUnitScheduleParametersSelect :: 0x0011;
kAudioUnitRemovePropertyListenerWithUserDataSelect :: 0x0012;
kMusicDeviceMIDIEventSelect :: 0x0101;
kMusicDeviceSysExSelect :: 0x0102;
kMusicDeviceStartNoteSelect :: 0x0105;
kMusicDeviceStopNoteSelect :: 0x0106;

// Properties
kAudioUnitProperty_ClassInfo :: 0;
kAudioUnitProperty_MakeConnection :: 1;
kAudioUnitProperty_SampleRate :: 2;
kAudioUnitProperty_ParameterList :: 3;
kAudioUnitProperty_ParameterInfo :: 4;
kAudioUnitProperty_StreamFormat :: 8;
kAudioUnitProperty_ElementCount :: 11;
kAudioUnitProperty_Latency :: 12;
kAudioUnitProperty_SupportedNumChannels :: 13;
kAudioUnitProperty_MaximumFramesPerSlice :: 14;
kAudioUnitProperty_ParameterValueStrings :: 16;
kAudioUnitProperty_TailTime :: 20;
kAudioUnitProperty_BypassEffect :: 21;
kAudioUnitProperty_LastRenderError :: 22;
kAudioUnitProperty_SetRenderCallback :: 23;
kAudioUnitProperty_FactoryPresets :: 24;
kAudioUnitProperty_HostCallbacks :: 27;
kAudioUnitProperty_InPlaceProcessing :: 29;
kAudioUnitProperty_ElementName :: 30;
kAudioUnitProperty_ParameterStringFromValue :: 33;
kAudioUnitProperty_PresentPreset :: 36;
kAudioUnitProperty_ParameterValueFromString :: 38;
kAudioUnitProperty_ShouldAllocateBuffer :: 51;
kMusicDeviceProperty_InstrumentCount :: 1000;
kAudioUnitProperty_CocoaUI :: 31;

// AUEventListenerNotify's event types
kAudioUnitEvent_ParameterValueChange :: 0;
kAudioUnitEvent_BeginParameterChangeGesture :: 1;
kAudioUnitEvent_EndParameterChangeGesture :: 2;
kAudioUnitEvent_PropertyChange :: 3;

// Errors
kAudio_UnimplementedError :: -4;
kAudio_ParamError :: -50;
kAudioUnitErr_InvalidProperty :: -10879;
kAudioUnitErr_InvalidParameter :: -10878;
kAudioUnitErr_InvalidElement :: -10877;
kAudioUnitErr_NoConnection :: -10876;
kAudioUnitErr_FailedInitialization :: -10875;
kAudioUnitErr_TooManyFramesToProcess :: -10874;
kAudioUnitErr_FormatNotSupported :: -10868;
kAudioUnitErr_Uninitialized :: -10867;
kAudioUnitErr_InvalidScope :: -10866;
kAudioUnitErr_PropertyNotWritable :: -10865;
kAudioUnitErr_CannotDoInCurrentContext :: -10863;
kAudioUnitErr_InvalidPropertyValue :: -10851;
kAudioUnitErr_PropertyNotInUse :: -10850;
kAudioUnitErr_Initialized :: -10849;

// Render action flags
kAudioUnitRenderAction_PreRender :: 4;
kAudioUnitRenderAction_PostRender :: 8;
kAudioUnitRenderAction_OutputIsSilence :: 16;

// AudioTimeStamp.mFlags
kAudioTimeStampSampleTimeValid :: 1;

// Parameter events
kParameterEvent_Immediate :: 1;
kParameterEvent_Ramped :: 2;

// Parameter units
kAudioUnitParameterUnit_Generic :: 0;
kAudioUnitParameterUnit_Indexed :: 1;
kAudioUnitParameterUnit_Boolean :: 2;
kAudioUnitParameterUnit_Percent :: 3;
kAudioUnitParameterUnit_Seconds :: 4;
kAudioUnitParameterUnit_Hertz :: 8;
kAudioUnitParameterUnit_Decibels :: 13;
kAudioUnitParameterUnit_Milliseconds :: 24;
kAudioUnitParameterUnit_CustomUnit :: 26;

// Parameter flags
kAudioUnitParameterFlag_CFNameRelease :: 0x10;
kAudioUnitParameterFlag_MeterReadOnly :: 0x8000;
kAudioUnitParameterFlag_ValuesHaveStrings :: 0x200000;
kAudioUnitParameterFlag_CanRamp :: 0x2000000;
kAudioUnitParameterFlag_DisplayLogarithmic :: 0x400000;
kAudioUnitParameterFlag_ExpertMode :: 0x4000000;
kAudioUnitParameterFlag_NonRealTime :: 0x1000000;
kAudioUnitParameterFlag_HasCFNameString :: 0x8000000;
kAudioUnitParameterFlag_IsReadable :: 0x40000000;
kAudioUnitParameterFlag_IsWritable :: 0x80000000;

// Stream formats
kAudioFormatLinearPCM :: 0x6C70636D;                 // 'lpcm'
kAudioFormatFlagIsFloat :: 1;
kAudioFormatFlagIsPacked :: 8;
kAudioFormatFlagIsNonInterleaved :: 32;
kAudioFormatFlagsNativeFloatPacked :: 9;

// Component types
kAudioUnitType_Effect :: 0x61756678;                 // 'aufx'
kAudioUnitType_MusicDevice :: 0x61756D75;            // 'aumu'
kAudioUnitType_MusicEffect :: 0x61756D66;            // 'aumf'
kAudioUnitType_MIDIProcessor :: 0x61756D69;          // 'aumi'

// CoreFoundation
kCFStringEncodingUTF8 :: 0x08000100;
kCFNumberSInt32Type :: 3;
kCFNumberSInt64Type :: 4;

noErr :: 0;

#if OS == .MACOS {
    audio_toolbox :: #system_library "AudioToolbox";
    core_foundation :: #system_library "CoreFoundation";

    AudioComponentRegister :: (inDesc: *AudioComponentDescription, inName: CFStringRef, inVersion: u32, inFactory: AudioComponentFactoryFunction) -> AudioComponent #foreign audio_toolbox;
    AudioComponentFindNext :: (inComponent: AudioComponent, inDesc: *AudioComponentDescription) -> AudioComponent #foreign audio_toolbox;
    AudioComponentInstanceNew :: (inComponent: AudioComponent, outInstance: *AudioComponentInstance) -> OSStatus #foreign audio_toolbox;
    AudioComponentInstanceDispose :: (inInstance: AudioComponentInstance) -> OSStatus #foreign audio_toolbox;
    AudioUnitInitialize :: (inUnit: AudioUnit) -> OSStatus #foreign audio_toolbox;
    AudioUnitUninitialize :: (inUnit: AudioUnit) -> OSStatus #foreign audio_toolbox;
    AudioUnitGetPropertyInfo :: (inUnit: AudioUnit, inID: AudioUnitPropertyID, inScope: AudioUnitScope, inElement: AudioUnitElement, outDataSize: *u32, outWritable: *Boolean) -> OSStatus #foreign audio_toolbox;
    AudioUnitGetProperty :: (inUnit: AudioUnit, inID: AudioUnitPropertyID, inScope: AudioUnitScope, inElement: AudioUnitElement, outData: *void, ioDataSize: *u32) -> OSStatus #foreign audio_toolbox;
    AudioUnitSetProperty :: (inUnit: AudioUnit, inID: AudioUnitPropertyID, inScope: AudioUnitScope, inElement: AudioUnitElement, inData: *void, inDataSize: u32) -> OSStatus #foreign audio_toolbox;
    AudioUnitGetParameter :: (inUnit: AudioUnit, inID: AudioUnitParameterID, inScope: AudioUnitScope, inElement: AudioUnitElement, outValue: *AudioUnitParameterValue) -> OSStatus #foreign audio_toolbox;
    AudioUnitSetParameter :: (inUnit: AudioUnit, inID: AudioUnitParameterID, inScope: AudioUnitScope, inElement: AudioUnitElement, inValue: AudioUnitParameterValue, inBufferOffsetInFrames: u32) -> OSStatus #foreign audio_toolbox;
    AudioUnitScheduleParameters :: (inUnit: AudioUnit, inParameterEvent: *AudioUnitParameterEvent, inNumParamEvents: u32) -> OSStatus #foreign audio_toolbox;
    AudioUnitRender :: (inUnit: AudioUnit, ioActionFlags: *AudioUnitRenderActionFlags, inTimeStamp: *AudioTimeStamp, inOutputBusNumber: u32, inNumberFrames: u32, ioData: *AudioBufferList) -> OSStatus #foreign audio_toolbox;
    AudioUnitReset :: (inUnit: AudioUnit, inScope: AudioUnitScope, inElement: AudioUnitElement) -> OSStatus #foreign audio_toolbox;
    MusicDeviceMIDIEvent :: (inUnit: AudioUnit, inStatus: u32, inData1: u32, inData2: u32, inOffsetSampleFrame: u32) -> OSStatus #foreign audio_toolbox;
    AUEventListenerNotify :: (inSendingListener: *void, inSendingObject: *void, inEvent: *AudioUnitEvent) -> OSStatus #foreign audio_toolbox;
    AUParameterSet :: (inSendingListener: *void, inSendingObject: *void, inParameter: *AudioUnitParameter, inValue: AudioUnitParameterValue, inBufferOffsetInFrames: u32) -> OSStatus #foreign audio_toolbox;

    CFRetain :: (cf: CFTypeRef) -> CFTypeRef #foreign core_foundation;
    CFRelease :: (cf: CFTypeRef) #foreign core_foundation;
    CFGetTypeID :: (cf: CFTypeRef) -> CFTypeID #foreign core_foundation;
    CFStringCreateWithCString :: (alloc: CFAllocatorRef, cStr: *u8, encoding: CFStringEncoding) -> CFStringRef #foreign core_foundation;
    CFStringGetCString :: (theString: CFStringRef, buffer: *u8, bufferSize: CFIndex, encoding: CFStringEncoding) -> Boolean #foreign core_foundation;
    CFStringGetTypeID :: () -> CFTypeID #foreign core_foundation;
    CFDictionaryCreateMutable :: (allocator: CFAllocatorRef, capacity: CFIndex, keyCallBacks: *void, valueCallBacks: *void) -> CFMutableDictionaryRef #foreign core_foundation;
    CFDictionarySetValue :: (theDict: CFMutableDictionaryRef, key: *void, value: *void) #foreign core_foundation;
    CFDictionaryGetValue :: (theDict: CFDictionaryRef, key: *void) -> *void #foreign core_foundation;
    CFDictionaryGetTypeID :: () -> CFTypeID #foreign core_foundation;
    CFNumberCreate :: (allocator: CFAllocatorRef, theType: CFNumberType, valuePtr: *void) -> CFNumberRef #foreign core_foundation;
    CFNumberGetValue :: (number: CFNumberRef, theType: CFNumberType, valuePtr: *void) -> Boolean #foreign core_foundation;
    CFNumberGetTypeID :: () -> CFTypeID #foreign core_foundation;
    CFDataCreate :: (allocator: CFAllocatorRef, bytes: *u8, length: CFIndex) -> CFDataRef #foreign core_foundation;
    CFDataGetLength :: (theData: CFDataRef) -> CFIndex #foreign core_foundation;
    CFDataGetBytePtr :: (theData: CFDataRef) -> *u8 #foreign core_foundation;
    CFDataGetTypeID :: () -> CFTypeID #foreign core_foundation;
    CFArrayCreate :: (allocator: CFAllocatorRef, values: **void, numValues: CFIndex, callBacks: *void) -> CFArrayRef #foreign core_foundation;
    CFArrayGetCount :: (theArray: CFArrayRef) -> CFIndex #foreign core_foundation;
    CFArrayGetValueAtIndex :: (theArray: CFArrayRef, idx: CFIndex) -> *void #foreign core_foundation;
    CFURLCreateFromFileSystemRepresentation :: (allocator: CFAllocatorRef, buffer: *u8, length: CFIndex, isDirectory: Boolean) -> CFURLRef #foreign core_foundation;

    // Pass their addresses: `*kCFTypeDictionaryKeyCallBacks`.
    kCFTypeDictionaryKeyCallBacks: [48] u8 #elsewhere core_foundation;
    kCFTypeDictionaryValueCallBacks: [40] u8 #elsewhere core_foundation;
    kCFTypeArrayCallBacks: [40] u8 #elsewhere core_foundation;
}
