// What the headers of the macOS SDK say about every declaration in c/module.jai, written by tools/layout.jai. Don't edit:
// CI writes it again on macos-arm64 and macos-x64 and fails if it differs. The README says what a Mac has confirmed so far.
// 24 structs and unions, 95 fields, 40 other types, 105 constants, 38 procedures, 3 global variables.
#import "Basic";
#import "Extensions/Testing";
Au_C :: #import "audio-unit/c";

layout_matches_the_sdk :: (t: *Test) {
    check_type(Au_C.OSStatus, "s32", "OSStatus");
    check_type(Au_C.OSType, "u32", "OSType");
    check_type(Au_C.Boolean, "u8", "Boolean");
    check_type(Au_C.AudioUnit, "*void", "AudioUnit");
    check_type(Au_C.AudioComponent, "*void", "AudioComponent");
    check_type(Au_C.AudioComponentInstance, "*void", "AudioComponentInstance");
    check_type(Au_C.AudioUnitPropertyID, "u32", "AudioUnitPropertyID");
    check_type(Au_C.AudioUnitScope, "u32", "AudioUnitScope");
    check_type(Au_C.AudioUnitElement, "u32", "AudioUnitElement");
    check_type(Au_C.AudioUnitParameterID, "u32", "AudioUnitParameterID");
    check_type(Au_C.AudioUnitParameterValue, "float32", "AudioUnitParameterValue");
    check_type(Au_C.AudioUnitRenderActionFlags, "u32", "AudioUnitRenderActionFlags");
    check_type(Au_C.AudioUnitParameterUnit, "u32", "AudioUnitParameterUnit");
    check_type(Au_C.AudioUnitParameterOptionFlags, "u32", "AudioUnitParameterOptionFlags");
    check_type(Au_C.AUParameterEventType, "u32", "AUParameterEventType");
    check_type(Au_C.MusicDeviceInstrumentID, "u32", "MusicDeviceInstrumentID");
    check_type(Au_C.MusicDeviceGroupID, "u32", "MusicDeviceGroupID");
    check_type(Au_C.NoteInstanceID, "u32", "NoteInstanceID");
    check_type(Au_C.CFTypeRef, "*void", "CFTypeRef");
    check_type(Au_C.CFURLRef, "*void", "CFURLRef");
    check_type(Au_C.CFStringRef, "*void", "CFStringRef");
    check_type(Au_C.CFDictionaryRef, "*void", "CFDictionaryRef");
    check_type(Au_C.CFMutableDictionaryRef, "*void", "CFMutableDictionaryRef");
    check_type(Au_C.CFDataRef, "*void", "CFDataRef");
    check_type(Au_C.CFArrayRef, "*void", "CFArrayRef");
    check_type(Au_C.CFNumberRef, "*void", "CFNumberRef");
    check_type(Au_C.CFAllocatorRef, "*void", "CFAllocatorRef");
    check_type(Au_C.CFPropertyListRef, "*void", "CFPropertyListRef");
    check_type(Au_C.CFIndex, "s64", "CFIndex");
    check_type(Au_C.CFTypeID, "u64", "CFTypeID");
    check_type(Au_C.CFStringEncoding, "u32", "CFStringEncoding");
    check_type(Au_C.CFNumberType, "s64", "CFNumberType");
    check_size(Au_C.AudioComponentDescription, 20, 4);
    check_field(Au_C.AudioComponentDescription, "componentType", 0, "u32");
    check_field(Au_C.AudioComponentDescription, "componentSubType", 4, "u32");
    check_field(Au_C.AudioComponentDescription, "componentManufacturer", 8, "u32");
    check_field(Au_C.AudioComponentDescription, "componentFlags", 12, "u32");
    check_field(Au_C.AudioComponentDescription, "componentFlagsMask", 16, "u32");
    check_size(Au_C.AudioStreamBasicDescription, 40, 8);
    check_field(Au_C.AudioStreamBasicDescription, "mSampleRate", 0, "float64");
    check_field(Au_C.AudioStreamBasicDescription, "mFormatID", 8, "u32");
    check_field(Au_C.AudioStreamBasicDescription, "mFormatFlags", 12, "u32");
    check_field(Au_C.AudioStreamBasicDescription, "mBytesPerPacket", 16, "u32");
    check_field(Au_C.AudioStreamBasicDescription, "mFramesPerPacket", 20, "u32");
    check_field(Au_C.AudioStreamBasicDescription, "mBytesPerFrame", 24, "u32");
    check_field(Au_C.AudioStreamBasicDescription, "mChannelsPerFrame", 28, "u32");
    check_field(Au_C.AudioStreamBasicDescription, "mBitsPerChannel", 32, "u32");
    check_field(Au_C.AudioStreamBasicDescription, "mReserved", 36, "u32");
    check_size(Au_C.AudioBuffer, 16, 8);
    check_field(Au_C.AudioBuffer, "mNumberChannels", 0, "u32");
    check_field(Au_C.AudioBuffer, "mDataByteSize", 4, "u32");
    check_field(Au_C.AudioBuffer, "mData", 8, "*void");
    check_size(Au_C.AudioBufferList, 24, 8);
    check_field(Au_C.AudioBufferList, "mNumberBuffers", 0, "u32");
    check_field(Au_C.AudioBufferList, "mBuffers", 8, "[1]AudioBuffer");
    check_size(Au_C.SMPTETime, 24, 4);
    check_field(Au_C.SMPTETime, "mSubframes", 0, "s16");
    check_field(Au_C.SMPTETime, "mSubframeDivisor", 2, "s16");
    check_field(Au_C.SMPTETime, "mCounter", 4, "u32");
    check_field(Au_C.SMPTETime, "mType", 8, "u32");
    check_field(Au_C.SMPTETime, "mFlags", 12, "u32");
    check_field(Au_C.SMPTETime, "mHours", 16, "s16");
    check_field(Au_C.SMPTETime, "mMinutes", 18, "s16");
    check_field(Au_C.SMPTETime, "mSeconds", 20, "s16");
    check_field(Au_C.SMPTETime, "mFrames", 22, "s16");
    check_size(Au_C.AudioTimeStamp, 64, 8);
    check_field(Au_C.AudioTimeStamp, "mSampleTime", 0, "float64");
    check_field(Au_C.AudioTimeStamp, "mHostTime", 8, "u64");
    check_field(Au_C.AudioTimeStamp, "mRateScalar", 16, "float64");
    check_field(Au_C.AudioTimeStamp, "mWordClockTime", 24, "u64");
    check_field(Au_C.AudioTimeStamp, "mSMPTETime", 32, "SMPTETime");
    check_field(Au_C.AudioTimeStamp, "mFlags", 56, "u32");
    check_field(Au_C.AudioTimeStamp, "mReserved", 60, "u32");
    check_type(Au_C.AURenderCallback, "(*void, *u32, *AudioTimeStamp, u32, u32, *AudioBufferList) -> s32", "AURenderCallback");
    check_type(Au_C.AudioUnitPropertyListenerProc, "(*void, *void, u32, u32, u32) -> void", "AudioUnitPropertyListenerProc");
    check_type(Au_C.AudioComponentFactoryFunction, "(*AudioComponentDescription) -> *AudioComponentPlugInInterface", "AudioComponentFactoryFunction");
    check_type(Au_C.AudioComponentMethod, "(...)", "AudioComponentMethod");
    check_size(Au_C.AURenderCallbackStruct, 16, 8);
    check_field(Au_C.AURenderCallbackStruct, "inputProc", 0, "(*void, *u32, *AudioTimeStamp, u32, u32, *AudioBufferList) -> s32");
    check_field(Au_C.AURenderCallbackStruct, "inputProcRefCon", 8, "*void");
    check_size(Au_C.AudioUnitConnection, 16, 8);
    check_field(Au_C.AudioUnitConnection, "sourceAudioUnit", 0, "*void");
    check_field(Au_C.AudioUnitConnection, "sourceOutputNumber", 8, "u32");
    check_field(Au_C.AudioUnitConnection, "destInputNumber", 12, "u32");
    check_size(Au_C.AUChannelInfo, 4, 2);
    check_field(Au_C.AUChannelInfo, "inChannels", 0, "s16");
    check_field(Au_C.AUChannelInfo, "outChannels", 2, "s16");
    check_size(Au_C.AUPreset, 16, 8);
    check_field(Au_C.AUPreset, "presetNumber", 0, "s32");
    check_field(Au_C.AUPreset, "presetName", 8, "*void");
    check_size(Au_C.AudioUnitParameterInfo, 104, 8);
    check_field(Au_C.AudioUnitParameterInfo, "name", 0, "[52]char");
    check_field(Au_C.AudioUnitParameterInfo, "unitName", 56, "*void");
    check_field(Au_C.AudioUnitParameterInfo, "clumpID", 64, "u32");
    check_field(Au_C.AudioUnitParameterInfo, "cfNameString", 72, "*void");
    check_field(Au_C.AudioUnitParameterInfo, "unit", 80, "u32");
    check_field(Au_C.AudioUnitParameterInfo, "minValue", 84, "float32");
    check_field(Au_C.AudioUnitParameterInfo, "maxValue", 88, "float32");
    check_field(Au_C.AudioUnitParameterInfo, "defaultValue", 92, "float32");
    check_field(Au_C.AudioUnitParameterInfo, "flags", 96, "u32");
    check_size(Au_C.AudioUnitParameterStringFromValue, 24, 8);
    check_field(Au_C.AudioUnitParameterStringFromValue, "inParamID", 0, "u32");
    check_field(Au_C.AudioUnitParameterStringFromValue, "inValue", 8, "*float32");
    check_field(Au_C.AudioUnitParameterStringFromValue, "outString", 16, "*void");
    check_size(Au_C.AudioUnitParameterValueFromString, 24, 8);
    check_field(Au_C.AudioUnitParameterValueFromString, "inParamID", 0, "u32");
    check_field(Au_C.AudioUnitParameterValueFromString, "inString", 8, "*void");
    check_field(Au_C.AudioUnitParameterValueFromString, "outValue", 16, "float32");
    check_size(Au_C.AudioUnitParameterEvent_Ramp, 16, 4);
    check_field(Au_C.AudioUnitParameterEvent_Ramp, "startBufferOffset", 0, "s32");
    check_field(Au_C.AudioUnitParameterEvent_Ramp, "durationInFrames", 4, "u32");
    check_field(Au_C.AudioUnitParameterEvent_Ramp, "startValue", 8, "float32");
    check_field(Au_C.AudioUnitParameterEvent_Ramp, "endValue", 12, "float32");
    check_size(Au_C.AudioUnitParameterEvent_Immediate, 8, 4);
    check_field(Au_C.AudioUnitParameterEvent_Immediate, "bufferOffset", 0, "u32");
    check_field(Au_C.AudioUnitParameterEvent_Immediate, "value", 4, "float32");
    check_size(Au_C.AudioUnitParameterEvent_Values, 16, 4);
    check_field(Au_C.AudioUnitParameterEvent_Values, "ramp", 0, "AudioUnitParameterEvent_Ramp");
    check_field(Au_C.AudioUnitParameterEvent_Values, "immediate", 0, "AudioUnitParameterEvent_Immediate");
    check_size(Au_C.AudioUnitParameterEvent, 32, 4);
    check_field(Au_C.AudioUnitParameterEvent, "scope", 0, "u32");
    check_field(Au_C.AudioUnitParameterEvent, "element", 4, "u32");
    check_field(Au_C.AudioUnitParameterEvent, "parameter", 8, "u32");
    check_field(Au_C.AudioUnitParameterEvent, "eventType", 12, "u32");
    check_field(Au_C.AudioUnitParameterEvent, "eventValues", 16, "AudioUnitParameterEvent_Values");
    check_type(Au_C.HostCallback_GetBeatAndTempo, "(*void, *float64, *float64) -> s32", "HostCallback_GetBeatAndTempo");
    check_type(Au_C.HostCallback_GetMusicalTimeLocation, "(*void, *u32, *float32, *u32, *float64) -> s32", "HostCallback_GetMusicalTimeLocation");
    check_type(Au_C.HostCallback_GetTransportState, "(*void, *u8, *u8, *float64, *u8, *float64, *float64) -> s32", "HostCallback_GetTransportState");
    check_type(Au_C.HostCallback_GetTransportState2, "(*void, *u8, *u8, *u8, *float64, *u8, *float64, *float64) -> s32", "HostCallback_GetTransportState2");
    check_size(Au_C.HostCallbackInfo, 40, 8);
    check_field(Au_C.HostCallbackInfo, "hostUserData", 0, "*void");
    check_field(Au_C.HostCallbackInfo, "beatAndTempoProc", 8, "(*void, *float64, *float64) -> s32");
    check_field(Au_C.HostCallbackInfo, "musicalTimeLocationProc", 16, "(*void, *u32, *float32, *u32, *float64) -> s32");
    check_field(Au_C.HostCallbackInfo, "transportStateProc", 24, "(*void, *u8, *u8, *float64, *u8, *float64, *float64) -> s32");
    check_field(Au_C.HostCallbackInfo, "transportStateProc2", 32, "(*void, *u8, *u8, *u8, *float64, *u8, *float64, *float64) -> s32");
    check_size(Au_C.AudioUnitParameter, 24, 8);
    check_field(Au_C.AudioUnitParameter, "mAudioUnit", 0, "*void");
    check_field(Au_C.AudioUnitParameter, "mParameterID", 8, "u32");
    check_field(Au_C.AudioUnitParameter, "mScope", 12, "u32");
    check_field(Au_C.AudioUnitParameter, "mElement", 16, "u32");
    check_size(Au_C.AudioUnitProperty, 24, 8);
    check_field(Au_C.AudioUnitProperty, "mAudioUnit", 0, "*void");
    check_field(Au_C.AudioUnitProperty, "mPropertyID", 8, "u32");
    check_field(Au_C.AudioUnitProperty, "mScope", 12, "u32");
    check_field(Au_C.AudioUnitProperty, "mElement", 16, "u32");
    check_size(Au_C.AudioUnitEvent_Argument, 24, 8);
    check_field(Au_C.AudioUnitEvent_Argument, "mParameter", 0, "AudioUnitParameter");
    check_field(Au_C.AudioUnitEvent_Argument, "mProperty", 0, "AudioUnitProperty");
    check_size(Au_C.AudioUnitEvent, 32, 8);
    check_field(Au_C.AudioUnitEvent, "mEventType", 0, "u32");
    check_field(Au_C.AudioUnitEvent, "mArgument", 8, "AudioUnitEvent_Argument");
    check_size(Au_C.AudioUnitCocoaViewInfo, 16, 8);
    check_field(Au_C.AudioUnitCocoaViewInfo, "mCocoaAUViewBundleLocation", 0, "*void");
    check_field(Au_C.AudioUnitCocoaViewInfo, "mCocoaAUViewClass", 8, "[1]*void");
    check_size(Au_C.AudioComponentPlugInInterface, 32, 8);
    check_field(Au_C.AudioComponentPlugInInterface, "Open", 0, "(*void, *void) -> s32");
    check_field(Au_C.AudioComponentPlugInInterface, "Close", 8, "(*void) -> s32");
    check_field(Au_C.AudioComponentPlugInInterface, "Lookup", 16, "(s16) -> (...)");
    check_field(Au_C.AudioComponentPlugInInterface, "reserved", 24, "*void");
    check_constant(Au_C.kAudioUnitScope_Global, 0, "kAudioUnitScope_Global");
    check_constant(Au_C.kAudioUnitScope_Input, 1, "kAudioUnitScope_Input");
    check_constant(Au_C.kAudioUnitScope_Output, 2, "kAudioUnitScope_Output");
    check_constant(Au_C.kAudioUnitInitializeSelect, 1, "kAudioUnitInitializeSelect");
    check_constant(Au_C.kAudioUnitUninitializeSelect, 2, "kAudioUnitUninitializeSelect");
    check_constant(Au_C.kAudioUnitGetPropertyInfoSelect, 3, "kAudioUnitGetPropertyInfoSelect");
    check_constant(Au_C.kAudioUnitGetPropertySelect, 4, "kAudioUnitGetPropertySelect");
    check_constant(Au_C.kAudioUnitSetPropertySelect, 5, "kAudioUnitSetPropertySelect");
    check_constant(Au_C.kAudioUnitGetParameterSelect, 6, "kAudioUnitGetParameterSelect");
    check_constant(Au_C.kAudioUnitSetParameterSelect, 7, "kAudioUnitSetParameterSelect");
    check_constant(Au_C.kAudioUnitResetSelect, 9, "kAudioUnitResetSelect");
    check_constant(Au_C.kAudioUnitAddPropertyListenerSelect, 10, "kAudioUnitAddPropertyListenerSelect");
    check_constant(Au_C.kAudioUnitRemovePropertyListenerSelect, 11, "kAudioUnitRemovePropertyListenerSelect");
    check_constant(Au_C.kAudioUnitAddRenderNotifySelect, 15, "kAudioUnitAddRenderNotifySelect");
    check_constant(Au_C.kAudioUnitRemoveRenderNotifySelect, 16, "kAudioUnitRemoveRenderNotifySelect");
    check_constant(Au_C.kAudioUnitRenderSelect, 14, "kAudioUnitRenderSelect");
    check_constant(Au_C.kAudioUnitScheduleParametersSelect, 17, "kAudioUnitScheduleParametersSelect");
    check_constant(Au_C.kAudioUnitRemovePropertyListenerWithUserDataSelect, 18, "kAudioUnitRemovePropertyListenerWithUserDataSelect");
    check_constant(Au_C.kMusicDeviceMIDIEventSelect, 257, "kMusicDeviceMIDIEventSelect");
    check_constant(Au_C.kMusicDeviceSysExSelect, 258, "kMusicDeviceSysExSelect");
    check_constant(Au_C.kMusicDeviceStartNoteSelect, 261, "kMusicDeviceStartNoteSelect");
    check_constant(Au_C.kMusicDeviceStopNoteSelect, 262, "kMusicDeviceStopNoteSelect");
    check_constant(Au_C.kAudioUnitProperty_ClassInfo, 0, "kAudioUnitProperty_ClassInfo");
    check_constant(Au_C.kAudioUnitProperty_MakeConnection, 1, "kAudioUnitProperty_MakeConnection");
    check_constant(Au_C.kAudioUnitProperty_SampleRate, 2, "kAudioUnitProperty_SampleRate");
    check_constant(Au_C.kAudioUnitProperty_ParameterList, 3, "kAudioUnitProperty_ParameterList");
    check_constant(Au_C.kAudioUnitProperty_ParameterInfo, 4, "kAudioUnitProperty_ParameterInfo");
    check_constant(Au_C.kAudioUnitProperty_StreamFormat, 8, "kAudioUnitProperty_StreamFormat");
    check_constant(Au_C.kAudioUnitProperty_ElementCount, 11, "kAudioUnitProperty_ElementCount");
    check_constant(Au_C.kAudioUnitProperty_Latency, 12, "kAudioUnitProperty_Latency");
    check_constant(Au_C.kAudioUnitProperty_SupportedNumChannels, 13, "kAudioUnitProperty_SupportedNumChannels");
    check_constant(Au_C.kAudioUnitProperty_MaximumFramesPerSlice, 14, "kAudioUnitProperty_MaximumFramesPerSlice");
    check_constant(Au_C.kAudioUnitProperty_ParameterValueStrings, 16, "kAudioUnitProperty_ParameterValueStrings");
    check_constant(Au_C.kAudioUnitProperty_TailTime, 20, "kAudioUnitProperty_TailTime");
    check_constant(Au_C.kAudioUnitProperty_BypassEffect, 21, "kAudioUnitProperty_BypassEffect");
    check_constant(Au_C.kAudioUnitProperty_LastRenderError, 22, "kAudioUnitProperty_LastRenderError");
    check_constant(Au_C.kAudioUnitProperty_SetRenderCallback, 23, "kAudioUnitProperty_SetRenderCallback");
    check_constant(Au_C.kAudioUnitProperty_FactoryPresets, 24, "kAudioUnitProperty_FactoryPresets");
    check_constant(Au_C.kAudioUnitProperty_HostCallbacks, 27, "kAudioUnitProperty_HostCallbacks");
    check_constant(Au_C.kAudioUnitProperty_InPlaceProcessing, 29, "kAudioUnitProperty_InPlaceProcessing");
    check_constant(Au_C.kAudioUnitProperty_ElementName, 30, "kAudioUnitProperty_ElementName");
    check_constant(Au_C.kAudioUnitProperty_ParameterStringFromValue, 33, "kAudioUnitProperty_ParameterStringFromValue");
    check_constant(Au_C.kAudioUnitProperty_PresentPreset, 36, "kAudioUnitProperty_PresentPreset");
    check_constant(Au_C.kAudioUnitProperty_ParameterValueFromString, 38, "kAudioUnitProperty_ParameterValueFromString");
    check_constant(Au_C.kAudioUnitProperty_ShouldAllocateBuffer, 51, "kAudioUnitProperty_ShouldAllocateBuffer");
    check_constant(Au_C.kMusicDeviceProperty_InstrumentCount, 1000, "kMusicDeviceProperty_InstrumentCount");
    check_constant(Au_C.kAudioUnitProperty_CocoaUI, 31, "kAudioUnitProperty_CocoaUI");
    check_constant(Au_C.kAudioUnitEvent_ParameterValueChange, 0, "kAudioUnitEvent_ParameterValueChange");
    check_constant(Au_C.kAudioUnitEvent_BeginParameterChangeGesture, 1, "kAudioUnitEvent_BeginParameterChangeGesture");
    check_constant(Au_C.kAudioUnitEvent_EndParameterChangeGesture, 2, "kAudioUnitEvent_EndParameterChangeGesture");
    check_constant(Au_C.kAudioUnitEvent_PropertyChange, 3, "kAudioUnitEvent_PropertyChange");
    check_constant(Au_C.kAudio_UnimplementedError, -4, "kAudio_UnimplementedError");
    check_constant(Au_C.kAudio_ParamError, -50, "kAudio_ParamError");
    check_constant(Au_C.kAudioUnitErr_InvalidProperty, -10879, "kAudioUnitErr_InvalidProperty");
    check_constant(Au_C.kAudioUnitErr_InvalidParameter, -10878, "kAudioUnitErr_InvalidParameter");
    check_constant(Au_C.kAudioUnitErr_InvalidElement, -10877, "kAudioUnitErr_InvalidElement");
    check_constant(Au_C.kAudioUnitErr_NoConnection, -10876, "kAudioUnitErr_NoConnection");
    check_constant(Au_C.kAudioUnitErr_FailedInitialization, -10875, "kAudioUnitErr_FailedInitialization");
    check_constant(Au_C.kAudioUnitErr_TooManyFramesToProcess, -10874, "kAudioUnitErr_TooManyFramesToProcess");
    check_constant(Au_C.kAudioUnitErr_FormatNotSupported, -10868, "kAudioUnitErr_FormatNotSupported");
    check_constant(Au_C.kAudioUnitErr_Uninitialized, -10867, "kAudioUnitErr_Uninitialized");
    check_constant(Au_C.kAudioUnitErr_InvalidScope, -10866, "kAudioUnitErr_InvalidScope");
    check_constant(Au_C.kAudioUnitErr_PropertyNotWritable, -10865, "kAudioUnitErr_PropertyNotWritable");
    check_constant(Au_C.kAudioUnitErr_CannotDoInCurrentContext, -10863, "kAudioUnitErr_CannotDoInCurrentContext");
    check_constant(Au_C.kAudioUnitErr_InvalidPropertyValue, -10851, "kAudioUnitErr_InvalidPropertyValue");
    check_constant(Au_C.kAudioUnitErr_PropertyNotInUse, -10850, "kAudioUnitErr_PropertyNotInUse");
    check_constant(Au_C.kAudioUnitErr_Initialized, -10849, "kAudioUnitErr_Initialized");
    check_constant(Au_C.kAudioUnitRenderAction_PreRender, 4, "kAudioUnitRenderAction_PreRender");
    check_constant(Au_C.kAudioUnitRenderAction_PostRender, 8, "kAudioUnitRenderAction_PostRender");
    check_constant(Au_C.kAudioUnitRenderAction_OutputIsSilence, 16, "kAudioUnitRenderAction_OutputIsSilence");
    check_constant(Au_C.kAudioTimeStampSampleTimeValid, 1, "kAudioTimeStampSampleTimeValid");
    check_constant(Au_C.kParameterEvent_Immediate, 1, "kParameterEvent_Immediate");
    check_constant(Au_C.kParameterEvent_Ramped, 2, "kParameterEvent_Ramped");
    check_constant(Au_C.kAudioUnitParameterUnit_Generic, 0, "kAudioUnitParameterUnit_Generic");
    check_constant(Au_C.kAudioUnitParameterUnit_Indexed, 1, "kAudioUnitParameterUnit_Indexed");
    check_constant(Au_C.kAudioUnitParameterUnit_Boolean, 2, "kAudioUnitParameterUnit_Boolean");
    check_constant(Au_C.kAudioUnitParameterUnit_Percent, 3, "kAudioUnitParameterUnit_Percent");
    check_constant(Au_C.kAudioUnitParameterUnit_Seconds, 4, "kAudioUnitParameterUnit_Seconds");
    check_constant(Au_C.kAudioUnitParameterUnit_Hertz, 8, "kAudioUnitParameterUnit_Hertz");
    check_constant(Au_C.kAudioUnitParameterUnit_Decibels, 13, "kAudioUnitParameterUnit_Decibels");
    check_constant(Au_C.kAudioUnitParameterUnit_Milliseconds, 24, "kAudioUnitParameterUnit_Milliseconds");
    check_constant(Au_C.kAudioUnitParameterUnit_CustomUnit, 26, "kAudioUnitParameterUnit_CustomUnit");
    check_constant(Au_C.kAudioUnitParameterFlag_CFNameRelease, 16, "kAudioUnitParameterFlag_CFNameRelease");
    check_constant(Au_C.kAudioUnitParameterFlag_MeterReadOnly, 32768, "kAudioUnitParameterFlag_MeterReadOnly");
    check_constant(Au_C.kAudioUnitParameterFlag_ValuesHaveStrings, 2097152, "kAudioUnitParameterFlag_ValuesHaveStrings");
    check_constant(Au_C.kAudioUnitParameterFlag_CanRamp, 33554432, "kAudioUnitParameterFlag_CanRamp");
    check_constant(Au_C.kAudioUnitParameterFlag_DisplayLogarithmic, 4194304, "kAudioUnitParameterFlag_DisplayLogarithmic");
    check_constant(Au_C.kAudioUnitParameterFlag_ExpertMode, 67108864, "kAudioUnitParameterFlag_ExpertMode");
    check_constant(Au_C.kAudioUnitParameterFlag_NonRealTime, 16777216, "kAudioUnitParameterFlag_NonRealTime");
    check_constant(Au_C.kAudioUnitParameterFlag_HasCFNameString, 134217728, "kAudioUnitParameterFlag_HasCFNameString");
    check_constant(Au_C.kAudioUnitParameterFlag_IsReadable, 1073741824, "kAudioUnitParameterFlag_IsReadable");
    check_constant(Au_C.kAudioUnitParameterFlag_IsWritable, 2147483648, "kAudioUnitParameterFlag_IsWritable");
    check_constant(Au_C.kAudioFormatLinearPCM, 1819304813, "kAudioFormatLinearPCM");
    check_constant(Au_C.kAudioFormatFlagIsFloat, 1, "kAudioFormatFlagIsFloat");
    check_constant(Au_C.kAudioFormatFlagIsPacked, 8, "kAudioFormatFlagIsPacked");
    check_constant(Au_C.kAudioFormatFlagIsNonInterleaved, 32, "kAudioFormatFlagIsNonInterleaved");
    check_constant(Au_C.kAudioFormatFlagsNativeFloatPacked, 9, "kAudioFormatFlagsNativeFloatPacked");
    check_constant(Au_C.kAudioUnitType_Effect, 1635083896, "kAudioUnitType_Effect");
    check_constant(Au_C.kAudioUnitType_MusicDevice, 1635085685, "kAudioUnitType_MusicDevice");
    check_constant(Au_C.kAudioUnitType_MusicEffect, 1635085670, "kAudioUnitType_MusicEffect");
    check_constant(Au_C.kAudioUnitType_MIDIProcessor, 1635085673, "kAudioUnitType_MIDIProcessor");
    check_constant(Au_C.kCFStringEncodingUTF8, 134217984, "kCFStringEncodingUTF8");
    check_constant(Au_C.kCFNumberSInt32Type, 3, "kCFNumberSInt32Type");
    check_constant(Au_C.kCFNumberSInt64Type, 4, "kCFNumberSInt64Type");
    check_constant(Au_C.noErr, 0, "noErr");
    #if OS == .MACOS {
        check_type(type_of(Au_C.AudioComponentRegister), "(*AudioComponentDescription, *void, u32, (*AudioComponentDescription) -> *AudioComponentPlugInInterface) -> *void", "AudioComponentRegister");
        check_type(type_of(Au_C.AudioComponentFindNext), "(*void, *AudioComponentDescription) -> *void", "AudioComponentFindNext");
        check_type(type_of(Au_C.AudioComponentInstanceNew), "(*void, **void) -> s32", "AudioComponentInstanceNew");
        check_type(type_of(Au_C.AudioComponentInstanceDispose), "(*void) -> s32", "AudioComponentInstanceDispose");
        check_type(type_of(Au_C.AudioUnitInitialize), "(*void) -> s32", "AudioUnitInitialize");
        check_type(type_of(Au_C.AudioUnitUninitialize), "(*void) -> s32", "AudioUnitUninitialize");
        check_type(type_of(Au_C.AudioUnitGetPropertyInfo), "(*void, u32, u32, u32, *u32, *u8) -> s32", "AudioUnitGetPropertyInfo");
        check_type(type_of(Au_C.AudioUnitGetProperty), "(*void, u32, u32, u32, *void, *u32) -> s32", "AudioUnitGetProperty");
        check_type(type_of(Au_C.AudioUnitSetProperty), "(*void, u32, u32, u32, *void, u32) -> s32", "AudioUnitSetProperty");
        check_type(type_of(Au_C.AudioUnitGetParameter), "(*void, u32, u32, u32, *float32) -> s32", "AudioUnitGetParameter");
        check_type(type_of(Au_C.AudioUnitSetParameter), "(*void, u32, u32, u32, float32, u32) -> s32", "AudioUnitSetParameter");
        check_type(type_of(Au_C.AudioUnitScheduleParameters), "(*void, *AudioUnitParameterEvent, u32) -> s32", "AudioUnitScheduleParameters");
        check_type(type_of(Au_C.AudioUnitRender), "(*void, *u32, *AudioTimeStamp, u32, u32, *AudioBufferList) -> s32", "AudioUnitRender");
        check_type(type_of(Au_C.AudioUnitReset), "(*void, u32, u32) -> s32", "AudioUnitReset");
        check_type(type_of(Au_C.MusicDeviceMIDIEvent), "(*void, u32, u32, u32, u32) -> s32", "MusicDeviceMIDIEvent");
        check_type(type_of(Au_C.AUEventListenerNotify), "(*void, *void, *AudioUnitEvent) -> s32", "AUEventListenerNotify");
        check_type(type_of(Au_C.AUParameterSet), "(*void, *void, *AudioUnitParameter, float32, u32) -> s32", "AUParameterSet");
        check_type(type_of(Au_C.CFRetain), "(*void) -> *void", "CFRetain");
        check_type(type_of(Au_C.CFRelease), "(*void) -> void", "CFRelease");
        check_type(type_of(Au_C.CFGetTypeID), "(*void) -> u64", "CFGetTypeID");
        check_type(type_of(Au_C.CFStringCreateWithCString), "(*void, *char, u32) -> *void", "CFStringCreateWithCString");
        check_type(type_of(Au_C.CFStringGetCString), "(*void, *char, s64, u32) -> u8", "CFStringGetCString");
        check_type(type_of(Au_C.CFStringGetTypeID), "() -> u64", "CFStringGetTypeID");
        check_type(type_of(Au_C.CFDictionaryCreateMutable), "(*void, s64, *struct, *struct) -> *void", "CFDictionaryCreateMutable");
        check_type(type_of(Au_C.CFDictionarySetValue), "(*void, *void, *void) -> void", "CFDictionarySetValue");
        check_type(type_of(Au_C.CFDictionaryGetValue), "(*void, *void) -> *void", "CFDictionaryGetValue");
        check_type(type_of(Au_C.CFDictionaryGetTypeID), "() -> u64", "CFDictionaryGetTypeID");
        check_type(type_of(Au_C.CFNumberCreate), "(*void, s64, *void) -> *void", "CFNumberCreate");
        check_type(type_of(Au_C.CFNumberGetValue), "(*void, s64, *void) -> u8", "CFNumberGetValue");
        check_type(type_of(Au_C.CFNumberGetTypeID), "() -> u64", "CFNumberGetTypeID");
        check_type(type_of(Au_C.CFDataCreate), "(*void, *u8, s64) -> *void", "CFDataCreate");
        check_type(type_of(Au_C.CFDataGetLength), "(*void) -> s64", "CFDataGetLength");
        check_type(type_of(Au_C.CFDataGetBytePtr), "(*void) -> *u8", "CFDataGetBytePtr");
        check_type(type_of(Au_C.CFDataGetTypeID), "() -> u64", "CFDataGetTypeID");
        check_type(type_of(Au_C.CFArrayCreate), "(*void, **void, s64, *struct) -> *void", "CFArrayCreate");
        check_type(type_of(Au_C.CFArrayGetCount), "(*void) -> s64", "CFArrayGetCount");
        check_type(type_of(Au_C.CFArrayGetValueAtIndex), "(*void, s64) -> *void", "CFArrayGetValueAtIndex");
        check_type(type_of(Au_C.CFURLCreateFromFileSystemRepresentation), "(*void, *u8, s64, u8) -> *void", "CFURLCreateFromFileSystemRepresentation");
        check_global(size_of(type_of(Au_C.kCFTypeDictionaryKeyCallBacks)), 48, "kCFTypeDictionaryKeyCallBacks");
        check_global(size_of(type_of(Au_C.kCFTypeDictionaryValueCallBacks)), 40, "kCFTypeDictionaryValueCallBacks");
        check_global(size_of(type_of(Au_C.kCFTypeArrayCallBacks)), 40, "kCFTypeArrayCallBacks");
    }
} @test

types_that_differ_are_told_apart :: (t: *Test) {
    Other :: struct { a: s32; }
    Callback :: #type (a: *void, b: *Other, c: float32) -> s32 #c_call;
    Jai_Callback :: #type (a: *void, b: *Other, c: float32) -> s32;
    expect(!type_is(Jai_Callback, "(*void, *Other, float32) -> s32"), "a procedure with a context");
    for string.["(*void, *Other, float32) -> s32", "(*struct, *Other, float32) -> s32", "((*u8) -> void, *Other, float32) -> s32"] expect(type_is(Callback, it), it);
    for string.[
        "(*void, *Other, float32) -> u32", "(*void, *Other, float32) -> void", "(*void, *Other) -> s32", "(*void, *Other, float32, u8) -> s32",
        "(*void, *void, float32) -> s32", "(u64, *Other, float32) -> s32", "(*void, *Other, float64) -> s32", "(*void, *Another, float32) -> s32", "*void", "(...)", "",
    ] expect(!type_is(Callback, it), it);
    expect(type_is(u8, "u8") && type_is(u8, "char") && !type_is(u8, "s8") && !type_is(u8, "u16") && !type_is(s8, "u8"));
    expect(type_is(*void, "(...)") && type_is(*void, "*u8") && !type_is(*void, "u64") && !type_is(*void, "*u8, u8"));
    expect(type_is([2] u16, "[2]u16") && !type_is([2] u16, "[3]u16") && !type_is([2] u16, "[2]s16") && !type_is([2] u16, "u32"));
} @test

#scope_file
// The official compiler has no align_of or offset_of.
After_A_Byte :: struct (T: Type) { byte: u8; value: T; }
alignment_of :: ($T: Type) -> int { return type_info(After_A_Byte(T)).members[1].offset_in_bytes; }

check_size :: ($T: Type, size: int, alignment: int) {
    expect(size_of(T) == size, tprint("size_of(%) is %, the SDK says %", T, size_of(T), size));
    expect(alignment_of(T) == alignment, tprint("the alignment of % is %, the SDK says %", T, alignment_of(T), alignment));
}

check_field :: ($T: Type, field: string, offset: int, type: string) {
    for (cast(*Type_Info_Struct) type_info(T)).members if it.name == field {
        expect(it.offset_in_bytes == offset, tprint("%.% is at %, the SDK says %", T, field, it.offset_in_bytes, offset));
        rest := type;
        expect(eat_type(it.type, *rest) && rest == "", tprint("%.%: the SDK says %", T, field, type));
        return;
    }
    expect(false, tprint("% has no %", T, field));
}

check_constant :: (value: s64, expected: s64, name: string) {
    expect(value == expected, tprint("% is %, the SDK says %", name, value, expected));
}

check_type :: ($T: Type, type: string, name: string) {
    expect(type_is(T, type), tprint("% is %, the SDK says %", name, T, type));
}

check_global :: (size: int, expected: int, name: string) {
    expect(size == expected, tprint("% has % bytes, the SDK says %", name, size, expected));
}

type_is :: ($T: Type, type: string) -> bool {
    rest := type;
    if !eat_type(type_info(T), *rest) return false;
    return rest == "";
}

// Whether the text begins with this type, as tools/layout.jai writes types, and the text after it. `*void` takes a pointer to
// anything, as in C. `char` is u8: C's text.
eat_type :: (info: *Type_Info, text: *string) -> bool {
    if info.type == {
        case .INTEGER;
            i := cast(*Type_Info_Integer) info;
            if !i.signed && i.runtime_size == 1 && eat(text, "char") return true;
            return eat(text, tprint("%1%2", ifx i.signed then "s" else "u", i.runtime_size * 8));
        case .FLOAT;
            return eat(text, tprint("float%", info.runtime_size * 8));
        case .STRUCT;
            return eat(text, (cast(*Type_Info_Struct) info).name);
        case .ARRAY;
            a := cast(*Type_Info_Array) info;
            if a.array_type != .FIXED return false;
            return eat(text, tprint("[%]", a.array_count)) && eat_type(a.element_type, text);
        case .POINTER;
            to := (cast(*Type_Info_Pointer) info).pointer_to;
            if to.type == .VOID {
                if !text.count || (text.*[0] != #char "*" && text.*[0] != #char "(") return false;
                return skip_type(text);
            }
            return eat(text, "*") && eat_type(to, text);
        case .PROCEDURE;
            p := cast(*Type_Info_Procedure) info;
            if !(p.procedure_flags & .IS_C_CALL) || !eat(text, "(") return false;      // C calls no procedure that wants a context
            for p.argument_types {
                if it_index && !eat(text, ", ") return false;
                if !eat_type(it, text) return false;
            }
            if !eat(text, ") -> ") return false;
            if p.return_types.count == 0 return eat(text, "void");
            return p.return_types.count == 1 && eat_type(p.return_types[0], text);
    }
    return false;
}

skip_type :: (text: *string) -> bool {
    if eat(text, "(...)") return true;
    if eat(text, "*") return skip_type(text);
    if eat(text, "(") {
        while !eat(text, ") -> ") {
            if !skip_type(text) return false;
            eat(text, ", ");
        }
        return skip_type(text);
    }
    count := 0;
    while count < text.count && is_word(text.*[count]) count += 1;
    advance(text, count);
    return count > 0;
}

// `word` at the start of the text, and no longer word.
eat :: (text: *string, word: string) -> bool {
    if text.count < word.count || !word.count return false;
    for 0..word.count - 1 if text.*[it] != word[it] return false;
    if text.count > word.count && is_word(word[word.count - 1]) && is_word(text.*[word.count]) return false;
    advance(text, word.count);
    return true;
}

is_word :: (c: u8) -> bool { return (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "_"; }
