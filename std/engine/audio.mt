## `SDL_AudioStream` device/bus/voice backend for the engine audio subsystem,
## layered over the deterministic mixer state in `std.audio`.
##
## Each logical bus owns an `SDL_AudioStream` bound to the default playback
## device (SDL migrates that logical device automatically across physical device
## hot-swaps). Voices are software-mixed in 48 kHz stereo F32 chunks into the
## bus streams; bus/master gains and mutes are applied through stream gain.

import std.audio as audio_mod
import std.c.libc as libc
import std.engine.events as events_mod
import std.engine.handle as handle_mod
import std.linear_algebra
import std.math as math
import std.mem.heap as heap
import std.sdl3 as sdl
import std.stb_vorbis as vorbis
import std.str

public const MIX_SAMPLE_RATE: int = 48000
public const MIX_CHANNELS: int = 2
public const MIX_CHUNK_FRAMES: ptr_uint = 512
public const MIX_BUFFER_FLOATS: ptr_uint = 1024
public const TARGET_QUEUED_BYTES: int = 16384
public const DEFAULT_AUDIO_DEVICE: uint = 0xFFFFFFFFu
public const BUS_STREAM_COUNT: ptr_uint = 5
public const CLIP_TAG: ubyte = 1ub
public const STREAM_TAG: ubyte = 2ub
public const VOICE_TAG: ubyte = 3ub
public const DEFAULT_POSITION_RANGE: float = 100.0
public const MIN_FILTER_CUTOFF: float = 20.0
public const MAX_FILTER_CUTOFF: float = 20000.0


public function low_pass_coefficient(cutoff_hz: float) -> float:
    if cutoff_hz <= 0.0:
        return 0.0
    var cutoff = cutoff_hz
    if cutoff < MIN_FILTER_CUTOFF:
        cutoff = MIN_FILTER_CUTOFF
    if cutoff > MAX_FILTER_CUTOFF:
        cutoff = MAX_FILTER_CUTOFF
    let omega = 6.283185307179586 * double<-cutoff / double<-MIX_SAMPLE_RATE
    var alpha = 1.0 - math.exp(-omega)
    if alpha < 0.0:
        alpha = 0.0
    if alpha > 1.0:
        alpha = 1.0
    return float<-alpha

public struct AudioClip:
    samples: ptr[float]?
    frame_count: uint

public struct AudioStream:
    samples: ptr[float]?
    frame_count: uint

public struct Voice:
    mixer_slot: ptr_uint
    clip_handle: handle_mod.Handle[AudioClip]
    stream_handle: handle_mod.Handle[AudioStream]
    use_stream: bool
    cursor: double
    looping: bool
    position_gain: float
    low_pass_enabled: bool
    low_pass_cutoff: float
    low_pass_left: float
    low_pass_right: float

public struct AudioBackend:
    mixer: audio_mod.Mixer
    clips: handle_mod.SlotMap[AudioClip]
    streams: handle_mod.SlotMap[AudioStream]
    voices: handle_mod.SlotMap[Voice]
    slot_handles: array[handle_mod.Handle[Voice], 32]
    bus_streams: array[ptr[sdl.AudioStream]?, 5]
    device: sdl.AudioDeviceID
    device_spec: sdl.AudioSpec
    mix_buffer: array[float, 1024]
    audio_subsystem: bool
    ready: bool
    attempted: bool
    listener_2d: vec2
    listener_3d_position: vec3
    listener_3d_forward: vec3
    listener_3d_up: vec3
    bus_low_pass_enabled: array[bool, 5]
    bus_low_pass_cutoff: array[float, 5]
    bus_low_pass_left: array[float, 5]
    bus_low_pass_right: array[float, 5]


struct PcmData:
    samples: ptr[float]?
    frame_count: uint


function mix_spec() -> sdl.AudioSpec:
    return sdl.AudioSpec(
        format = sdl.AudioFormat.SDL_AUDIO_F32,
        channels = MIX_CHANNELS,
        freq = MIX_SAMPLE_RATE,
    )


function valid_pcm_byte_length(length: int) -> bool:
    return length > 0 and length % 8 == 0


function specs_equal(left: sdl.AudioSpec, right: sdl.AudioSpec) -> bool:
    return left.format == right.format and left.channels == right.channels and left.freq == right.freq


function convert_to_mix(src_spec: sdl.AudioSpec, src_data: const_ptr[ubyte], src_len: int) -> Option[PcmData]:
    if src_len <= 0:
        return Option[PcmData].none
    let destination_spec = mix_spec()
    if specs_equal(src_spec, destination_spec):
        if not valid_pcm_byte_length(src_len):
            return Option[PcmData].none
        let frame_count = uint<-(src_len / 8)
        let sample_count = ptr_uint<-frame_count * 2u
        let storage = unsafe: ptr[float]<-heap.must_alloc_bytes(sample_count * ptr_uint<-size_of (float))
        unsafe:
            heap.copy_bytes(ptr[ubyte]<-storage, src_data, ptr_uint<-src_len)
        return Option[PcmData].some(value = PcmData(samples = storage, frame_count = frame_count))
    var raw_destination: ptr[ubyte] = zero[ptr[ubyte]]
    var destination_len: int = src_len
    if not sdl.convert_audio_samples(
        const_ptr_of(src_spec),
        src_data,
        src_len,
        const_ptr_of(destination_spec),
        ptr_of(raw_destination),
        ptr_of(destination_len),
    ):
        return Option[PcmData].none
    var destination_option: ptr[ubyte]?= null
    destination_option = raw_destination
    let destination = destination_option else:
        return Option[PcmData].none
    if not valid_pcm_byte_length(destination_len):
        sdl.free(unsafe: ptr[void]<-raw_destination)
        return Option[PcmData].none
    let frame_count = uint<-(destination_len / 8)
    let sample_count = ptr_uint<-frame_count * 2u
    let storage = unsafe: ptr[float]<-heap.must_alloc_bytes(sample_count * ptr_uint<-size_of (float))
    unsafe:
        heap.copy_bytes(ptr[ubyte]<-storage, raw_destination, ptr_uint<-destination_len)
    sdl.free(unsafe: ptr[void]<-raw_destination)
    return Option[PcmData].some(value = PcmData(samples = storage, frame_count = frame_count))


function decode_wav(path: str) -> Option[PcmData]:
    var spec = zero[sdl.AudioSpec]
    var data: ptr[ubyte] = zero[ptr[ubyte]]
    var length: uint = 0u
    if not sdl.load_wav(path, ptr_of(spec), ptr_of(data), ptr_of(length)):
        return Option[PcmData].none
    var data_option: ptr[ubyte]?= null
    data_option = data
    let wav_data = data_option else:
        return Option[PcmData].none
    let converted = convert_to_mix(spec, unsafe: const_ptr[ubyte]<-wav_data, int<-length) else:
        sdl.free(unsafe: ptr[void]<-wav_data)
        return Option[PcmData].none
    sdl.free(unsafe: ptr[void]<-wav_data)
    return Option[PcmData].some(value = converted)


function decode_ogg(path: str) -> Option[PcmData]:
    var channels: int = 0
    var sample_rate: int = 0
    var output_raw: ptr[short] = zero[ptr[short]]
    let decoded = vorbis.decode_filename(path, ptr_of(channels), ptr_of(sample_rate), ptr_of(output_raw))
    if decoded <= 0:
        return Option[PcmData].none
    var output_option: ptr[short]?= null
    output_option = output_raw
    let output = output_option else:
        return Option[PcmData].none
    var spec = zero[sdl.AudioSpec]
    spec.format = sdl.AudioFormat.SDL_AUDIO_S16LE
    spec.channels = channels
    spec.freq = sample_rate
    let byte_len = decoded * channels * 2
    let converted = convert_to_mix(spec, unsafe: const_ptr[ubyte]<-output, byte_len) else:
        libc.free(unsafe: ptr[void]<-output_raw)
        return Option[PcmData].none
    libc.free(unsafe: ptr[void]<-output_raw)
    return Option[PcmData].some(value = converted)


function decode_wav_memory(data: const_span[ubyte]) -> Option[PcmData]:
    let io = sdl.io_from_const_mem(unsafe: const_ptr[void]<-data.data, data.len) else:
        return Option[PcmData].none
    var spec = zero[sdl.AudioSpec]
    var wav_data: ptr[ubyte] = zero[ptr[ubyte]]
    var length: uint = 0u
    if not sdl.load_wav_io(io, true, ptr_of(spec), ptr_of(wav_data), ptr_of(length)):
        return Option[PcmData].none
    var data_option: ptr[ubyte]?= null
    data_option = wav_data
    let resolved = data_option else:
        return Option[PcmData].none
    let converted = convert_to_mix(spec, unsafe: const_ptr[ubyte]<-resolved, int<-length)
    sdl.free(unsafe: ptr[void]<-resolved)
    match converted:
        Option.some as payload:
            return Option[PcmData].some(value = payload.value)
        Option.none:
            return Option[PcmData].none


function decode_ogg_memory(data: const_span[ubyte]) -> Option[PcmData]:
    var channels: int = 0
    var sample_rate: int = 0
    var output_raw: ptr[short] = zero[ptr[short]]
    let decoded = vorbis.decode_memory(
        unsafe: const_ptr[ubyte]<-data.data,
        int<-data.len,
        ptr_of(channels),
        ptr_of(sample_rate),
        ptr_of(output_raw),
    )
    if decoded <= 0:
        return Option[PcmData].none
    var output_option: ptr[short]?= null
    output_option = output_raw
    let output = output_option else:
        return Option[PcmData].none
    var spec = zero[sdl.AudioSpec]
    spec.format = sdl.AudioFormat.SDL_AUDIO_S16LE
    spec.channels = channels
    spec.freq = sample_rate
    let byte_len = decoded * channels * 2
    let converted = convert_to_mix(spec, unsafe: const_ptr[ubyte]<-output, byte_len)
    libc.free(unsafe: ptr[void]<-output_raw)
    match converted:
        Option.some as payload:
            return Option[PcmData].some(value = payload.value)
        Option.none:
            return Option[PcmData].none


function decode_clip_memory(data: const_span[ubyte], path: str) -> Option[PcmData]:
    if path.ends_with(".ogg") or path.ends_with(".OGG"):
        return decode_ogg_memory(data)
    return decode_wav_memory(data)


function release_pcm_samples(samples: ptr[float]?) -> void:
    heap.release(samples)


function free_clips(clips: ref[handle_mod.SlotMap[AudioClip]]) -> void:
    let count = clips.slot_count()
    var slot: ptr_uint = 0
    while slot < count:
        let occupied = clips.occupied.get(slot) else:
            break
        if unsafe: read(occupied):
            let item = clips.items.get(slot) else:
                break
            let clip = unsafe: read(item)
            release_pcm_samples(clip.samples)
            unsafe: read(item) = zero[AudioClip]
        slot += 1


function free_streams(streams: ref[handle_mod.SlotMap[AudioStream]]) -> void:
    let count = streams.slot_count()
    var slot: ptr_uint = 0
    while slot < count:
        let occupied = streams.occupied.get(slot) else:
            break
        if unsafe: read(occupied):
            let item = streams.items.get(slot) else:
                break
            let stream = unsafe: read(item)
            release_pcm_samples(stream.samples)
            unsafe: read(item) = zero[AudioStream]
        slot += 1


extending AudioBackend:
    public static function empty() -> AudioBackend:
        var backend = zero[AudioBackend]
        backend.mixer = audio_mod.Mixer.create()
        backend.clips = handle_mod.SlotMap[AudioClip].create(CLIP_TAG)
        backend.streams = handle_mod.SlotMap[AudioStream].create(STREAM_TAG)
        backend.voices = handle_mod.SlotMap[Voice].with_capacity(
            audio_mod.VOICE_CAPACITY,
            VOICE_TAG,
        )
        backend.ready = true
        backend.attempted = false
        return backend

    public static function create() -> AudioBackend:
        var backend = AudioBackend.empty()
        backend.attempted = true
        backend.try_open_device()
        return backend

    public function is_ready() -> bool:
        return this.ready

    public function has_device() -> bool:
        return this.device != 0

    public function is_attempted() -> bool:
        return this.attempted

    editable function close_failed_device(device: sdl.AudioDeviceID) -> void:
        var bus: ptr_uint = 0
        while bus < BUS_STREAM_COUNT:
            if this.bus_streams[bus] != null:
                let stream = this.bus_streams[bus] else:
                    bus += 1
                    continue
                sdl.unbind_audio_stream(stream)
                sdl.destroy_audio_stream(stream)
                this.bus_streams[bus] = null
            bus += 1
        if device != 0:
            sdl.close_audio_device(device)
        this.device = 0
        if this.audio_subsystem:
            sdl.quit_sub_system(sdl.INIT_AUDIO)
            this.audio_subsystem = false

    editable function try_open_device() -> void:
        if not sdl.init_sub_system(sdl.INIT_AUDIO):
            return
        this.audio_subsystem = true
        let requested = mix_spec()
        let device = sdl.open_audio_device(DEFAULT_AUDIO_DEVICE, const_ptr_of(requested))
        if device == 0:
            sdl.quit_sub_system(sdl.INIT_AUDIO)
            this.audio_subsystem = false
            return
        var actual_spec = zero[sdl.AudioSpec]
        var sample_frames: int = 0
        if not sdl.get_audio_device_format(device, ptr_of(actual_spec), ptr_of(sample_frames)):
            actual_spec = requested
        this.device = device
        this.device_spec = actual_spec
        var bus: ptr_uint = 0
        while bus < BUS_STREAM_COUNT:
            let stream = sdl.create_audio_stream(const_ptr_of(requested), const_ptr_of(actual_spec)) else:
                this.close_failed_device(device)
                return
            if not sdl.bind_audio_stream(device, stream):
                sdl.destroy_audio_stream(stream)
                this.close_failed_device(device)
                return
            this.bus_streams[bus] = stream
            bus += 1
        let _ = sdl.resume_audio_device(device)
        this.apply_bus_gains()
        this.update(0.0)

    public editable function release() -> void:
        free_clips(ref_of(this.clips))
        free_streams(ref_of(this.streams))
        this.clips.release()
        this.streams.release()
        this.voices.release()
        let device = this.device
        var bus: ptr_uint = 0
        while bus < BUS_STREAM_COUNT:
            if this.bus_streams[bus] != null:
                let stream = this.bus_streams[bus] else:
                    bus += 1
                    continue
                sdl.unbind_audio_stream(stream)
                sdl.destroy_audio_stream(stream)
                this.bus_streams[bus] = null
            bus += 1
        if device != 0:
            sdl.close_audio_device(device)
        this.device = 0
        if this.audio_subsystem:
            sdl.quit_sub_system(sdl.INIT_AUDIO)
            this.audio_subsystem = false
        this.ready = false

    public editable function load_wav(path: str) -> handle_mod.Handle[AudioClip]:
        let pcm = decode_wav(path) else:
            return handle_mod.Handle[AudioClip].invalid()
        return this.clips.insert(AudioClip(samples = pcm.samples, frame_count = pcm.frame_count))

    public editable function load_ogg(path: str) -> handle_mod.Handle[AudioClip]:
        let pcm = decode_ogg(path) else:
            return handle_mod.Handle[AudioClip].invalid()
        return this.clips.insert(AudioClip(samples = pcm.samples, frame_count = pcm.frame_count))

    public function has_clip(clip_handle: handle_mod.Handle[AudioClip]) -> bool:
        return this.clips.contains(clip_handle)

    public function has_stream(stream_handle: handle_mod.Handle[AudioStream]) -> bool:
        return this.streams.contains(stream_handle)

    public editable function unload_clip(
        clip_handle: handle_mod.Handle[AudioClip],
    ) -> bool:
        let removed = this.clips.remove(clip_handle) else:
            return false
        release_pcm_samples(removed.samples)
        return true

    public editable function unload_stream(
        stream_handle: handle_mod.Handle[AudioStream],
    ) -> bool:
        let removed = this.streams.remove(stream_handle) else:
            return false
        release_pcm_samples(removed.samples)
        return true

    public editable function load_clip(path: str) -> handle_mod.Handle[AudioClip]:
        if path.ends_with(".ogg") or path.ends_with(".OGG"):
            return this.load_ogg(path)
        return this.load_wav(path)

    public editable function create_clip_placeholder() -> handle_mod.Handle[AudioClip]:
        return this.clips.insert(AudioClip(samples = null, frame_count = 0u))

    public editable function replace_clip_from_bytes(
        clip_handle: handle_mod.Handle[AudioClip],
        data: const_span[ubyte],
        path: str,
    ) -> bool:
        let pcm_opt = decode_clip_memory(data, path)
        let pcm = pcm_opt else:
            return false
        let entry_ptr = this.clips.get(clip_handle) else:
            release_pcm_samples(pcm.samples)
            return false
        let old = unsafe: read(entry_ptr)
        release_pcm_samples(old.samples)
        unsafe:
            read(entry_ptr) = AudioClip(
                samples = pcm.samples,
                frame_count = pcm.frame_count,
            )
        return true

    public editable function create_clip_from_pcm(
        samples: const_span[float],
        sample_rate: int,
    ) -> handle_mod.Handle[AudioClip]:
        if samples.len < 2 or samples.len % 2 != 0:
            fatal(c"audio.create_clip_from_pcm requires interleaved stereo samples")
        if sample_rate <= 0:
            fatal(c"audio.create_clip_from_pcm requires a positive sample rate")
        var spec = mix_spec()
        spec.freq = sample_rate
        let src_len = samples.len * ptr_uint<-size_of (float)
        let converted = convert_to_mix(
            spec,
            unsafe: const_ptr[ubyte]<-samples.data,
            int<-src_len,
        ) else:
            fatal(f"audio.create_clip_from_pcm conversion failed: #{sdl.get_error()}")
        return this.clips.insert(AudioClip(samples = converted.samples, frame_count = converted.frame_count))

    public editable function load_stream_wav(path: str) -> handle_mod.Handle[AudioStream]:
        let pcm = decode_wav(path) else:
            return handle_mod.Handle[AudioStream].invalid()
        return this.streams.insert(AudioStream(samples = pcm.samples, frame_count = pcm.frame_count))

    public editable function load_stream_ogg(path: str) -> handle_mod.Handle[AudioStream]:
        let pcm = decode_ogg(path) else:
            return handle_mod.Handle[AudioStream].invalid()
        return this.streams.insert(AudioStream(samples = pcm.samples, frame_count = pcm.frame_count))

    public editable function load_stream(path: str) -> handle_mod.Handle[AudioStream]:
        if path.ends_with(".ogg") or path.ends_with(".OGG"):
            return this.load_stream_ogg(path)
        return this.load_stream_wav(path)

    public editable function create_stream_from_pcm(
        samples: const_span[float],
        sample_rate: int,
    ) -> handle_mod.Handle[AudioStream]:
        if samples.len < 2 or samples.len % 2 != 0:
            fatal(c"audio.create_stream_from_pcm requires interleaved stereo samples")
        if sample_rate <= 0:
            fatal(c"audio.create_stream_from_pcm requires a positive sample rate")
        var spec = mix_spec()
        spec.freq = sample_rate
        let src_len = samples.len * ptr_uint<-size_of (float)
        let converted = convert_to_mix(
            spec,
            unsafe: const_ptr[ubyte]<-samples.data,
            int<-src_len,
        ) else:
            fatal(f"audio.create_stream_from_pcm conversion failed: #{sdl.get_error()}")
        return this.streams.insert(AudioStream(samples = converted.samples, frame_count = converted.frame_count))

    editable function alloc_voice(
        clip_handle: handle_mod.Handle[AudioClip],
        stream_handle: handle_mod.Handle[AudioStream],
        use_stream: bool,
        bus: int,
        volume: float,
        pitch: float,
        pan: float,
        priority: int,
        looping: bool,
    ) -> handle_mod.Handle[Voice]:
        if not this.ready:
            return handle_mod.Handle[Voice].invalid()
        let slot = this.mixer.play(0, priority, bus)
        if slot >= audio_mod.VOICE_CAPACITY:
            return handle_mod.Handle[Voice].invalid()
        let previous = this.slot_handles[slot]
        if previous.raw_id() != 0:
            let _ = this.voices.remove(previous)
        let voice = Voice(
            mixer_slot = slot,
            clip_handle = clip_handle,
            stream_handle = stream_handle,
            use_stream = use_stream,
            cursor = 0.0,
            looping = looping,
            position_gain = 1.0,
        )
        let voice_handle = this.voices.insert(voice)
        this.slot_handles[slot] = voice_handle
        this.mixer.set_voice_gain(slot, volume)
        this.mixer.set_voice_pitch(slot, pitch)
        this.mixer.set_voice_pan(slot, pan)
        return voice_handle

    public editable function play_sound(
        clip_handle: handle_mod.Handle[AudioClip],
        volume: float = 1.0,
        pitch: float = 1.0,
        pan: float = 0.0,
        priority: int = 0,
    ) -> handle_mod.Handle[Voice]:
        let clip_entry = this.clips.get(clip_handle) else:
            return handle_mod.Handle[Voice].invalid()
        if unsafe: read(clip_entry).samples == null:
            return handle_mod.Handle[Voice].invalid()
        return this.alloc_voice(
            clip_handle,
            handle_mod.Handle[AudioStream].invalid(),
            false,
            audio_mod.BUS_SFX,
            volume,
            pitch,
            pan,
            priority,
            false,
        )

    public editable function play_music(
        stream_handle: handle_mod.Handle[AudioStream],
        volume: float = 1.0,
        pitch: float = 1.0,
        looping: bool = true,
        priority: int = 100,
    ) -> handle_mod.Handle[Voice]:
        let stream_entry = this.streams.get(stream_handle) else:
            return handle_mod.Handle[Voice].invalid()
        if unsafe: read(stream_entry).samples == null:
            return handle_mod.Handle[Voice].invalid()
        return this.alloc_voice(
            handle_mod.Handle[AudioClip].invalid(),
            stream_handle,
            true,
            audio_mod.BUS_MUSIC,
            volume,
            pitch,
            0.0,
            priority,
            looping,
        )

    public editable function play_clip(
        clip_handle: handle_mod.Handle[AudioClip],
        bus: int,
        volume: float = 1.0,
        pitch: float = 1.0,
        pan: float = 0.0,
        priority: int = 0,
        looping: bool = false,
    ) -> handle_mod.Handle[Voice]:
        let clip_entry = this.clips.get(clip_handle) else:
            return handle_mod.Handle[Voice].invalid()
        if unsafe: read(clip_entry).samples == null:
            return handle_mod.Handle[Voice].invalid()
        return this.alloc_voice(
            clip_handle,
            handle_mod.Handle[AudioStream].invalid(),
            false,
            bus,
            volume,
            pitch,
            pan,
            priority,
            looping,
        )

    public editable function play_stream(
        stream_handle: handle_mod.Handle[AudioStream],
        bus: int,
        volume: float = 1.0,
        pitch: float = 1.0,
        pan: float = 0.0,
        priority: int = 100,
        looping: bool = true,
    ) -> handle_mod.Handle[Voice]:
        let stream_entry = this.streams.get(stream_handle) else:
            return handle_mod.Handle[Voice].invalid()
        if unsafe: read(stream_entry).samples == null:
            return handle_mod.Handle[Voice].invalid()
        return this.alloc_voice(
            handle_mod.Handle[AudioClip].invalid(),
            stream_handle,
            true,
            bus,
            volume,
            pitch,
            pan,
            priority,
            looping,
        )

    function voice_mixer_slot(voice_handle: handle_mod.Handle[Voice]) -> int:
        let entry = this.voices.get(voice_handle) else:
            return -1
        return int<-unsafe: read(entry).mixer_slot

    editable function set_voice_position_gain(
        voice_handle: handle_mod.Handle[Voice],
        gain: float,
    ) -> void:
        let entry = this.voices.get(voice_handle) else:
            return
        var clamped = gain
        if clamped < 0.0:
            clamped = 0.0
        if clamped > 1.0:
            clamped = 1.0
        unsafe: read(entry).position_gain = clamped

    public editable function set_voice_volume(voice_handle: handle_mod.Handle[Voice], volume: float) -> void:
        let slot = this.voice_mixer_slot(voice_handle)
        if slot < 0:
            return
        this.mixer.set_voice_gain(ptr_uint<-slot, volume)

    public editable function set_voice_pitch(voice_handle: handle_mod.Handle[Voice], pitch: float) -> void:
        let slot = this.voice_mixer_slot(voice_handle)
        if slot < 0:
            return
        this.mixer.set_voice_pitch(ptr_uint<-slot, pitch)

    public editable function set_voice_pan(voice_handle: handle_mod.Handle[Voice], pan: float) -> void:
        let slot = this.voice_mixer_slot(voice_handle)
        if slot < 0:
            return
        this.mixer.set_voice_pan(ptr_uint<-slot, pan)

    public editable function set_voice_position_2d(
        voice_handle: handle_mod.Handle[Voice],
        source: vec2,
        listener: vec2,
        max_distance: float = 100.0,
    ) -> void:
        var range = max_distance
        if range <= 0.0:
            range = DEFAULT_POSITION_RANGE
        let dx = source.x - listener.x
        let dy = source.y - listener.y
        let distance = float<-math.sqrt(double<-(dx * dx + dy * dy))
        let attenuation = if distance >= range: 0.0 else: 1.0 - distance / range
        this.set_voice_position_gain(voice_handle, attenuation)
        var pan = dx / range
        if pan < -1.0:
            pan = -1.0
        if pan > 1.0:
            pan = 1.0
        this.set_voice_pan(voice_handle, pan)

    public editable function set_voice_position_3d(
        voice_handle: handle_mod.Handle[Voice],
        source: vec3,
        listener: vec3,
        max_distance: float = 100.0,
    ) -> void:
        var range = max_distance
        if range <= 0.0:
            range = DEFAULT_POSITION_RANGE
        let dx = source.x - listener.x
        let dy = source.y - listener.y
        let dz = source.z - listener.z
        let distance = float<-math.sqrt(double<-(dx * dx + dy * dy + dz * dz))
        let attenuation = if distance >= range: 0.0 else: 1.0 - distance / range
        this.set_voice_position_gain(voice_handle, attenuation)
        var pan = dx / range
        if pan < -1.0:
            pan = -1.0
        if pan > 1.0:
            pan = 1.0
        this.set_voice_pan(voice_handle, pan)

    public editable function set_listener_2d(position: vec2) -> void:
        this.listener_2d = position

    public editable function set_listener_3d(position: vec3, forward: vec3, up: vec3) -> void:
        var safe_forward = forward
        if safe_forward.length_squared() <= 0.0000001:
            safe_forward = vec3(x = 0.0, y = 0.0, z = -1.0)
        else:
            safe_forward = safe_forward.normalized()
        var safe_up = up
        if safe_up.length_squared() <= 0.0000001:
            safe_up = vec3(x = 0.0, y = 1.0, z = 0.0)
        else:
            safe_up = safe_up.normalized()
        this.listener_3d_position = position
        this.listener_3d_forward = safe_forward
        this.listener_3d_up = safe_up

    public editable function set_voice_listener_2d(
        voice_handle: handle_mod.Handle[Voice],
        source: vec2,
        max_distance: float = 100.0,
    ) -> void:
        this.set_voice_position_2d(voice_handle, source, this.listener_2d, max_distance)

    public editable function set_voice_listener_3d(
        voice_handle: handle_mod.Handle[Voice],
        source: vec3,
        max_distance: float = 100.0,
    ) -> void:
        var range = max_distance
        if range <= 0.0:
            range = DEFAULT_POSITION_RANGE
        let listener = this.listener_3d_position
        let dx = source.x - listener.x
        let dy = source.y - listener.y
        let dz = source.z - listener.z
        let distance = float<-math.sqrt(double<-(dx * dx + dy * dy + dz * dz))
        let attenuation = if distance >= range: 0.0 else: 1.0 - distance / range
        this.set_voice_position_gain(voice_handle, attenuation)
        var right = this.listener_3d_forward.cross(this.listener_3d_up)
        if right.length_squared() <= 0.0000001:
            right = vec3(x = 1.0, y = 0.0, z = 0.0)
        else:
            right = right.normalized()
        var pan = (dx * right.x + dy * right.y + dz * right.z) / range
        if pan < -1.0:
            pan = -1.0
        if pan > 1.0:
            pan = 1.0
        this.set_voice_pan(voice_handle, pan)

    public editable function fade_voice_out(
        voice_handle: handle_mod.Handle[Voice],
        duration_sec: float,
    ) -> void:
        let slot = this.voice_mixer_slot(voice_handle)
        if slot < 0:
            return
        this.mixer.fade_out(ptr_uint<-slot, duration_sec)

    public editable function stop_voice(voice_handle: handle_mod.Handle[Voice]) -> void:
        let slot = this.voice_mixer_slot(voice_handle)
        if slot < 0:
            return
        this.mixer.stop(ptr_uint<-slot)
        let _ = this.voices.remove(voice_handle)
        this.slot_handles[ptr_uint<-slot] = handle_mod.Handle[Voice].invalid()

    public function is_voice_active(voice_handle: handle_mod.Handle[Voice]) -> bool:
        let slot = this.voice_mixer_slot(voice_handle)
        if slot < 0:
            return false
        return this.mixer.voices[ptr_uint<-slot].active

    public function active_voice_count() -> ptr_uint:
        return this.mixer.active_count()

    public editable function set_master_volume(volume: float) -> void:
        this.mixer.set_master_volume(volume)
        this.apply_bus_gains()

    public editable function set_master_muted(muted: bool) -> void:
        this.mixer.set_master_muted(muted)
        this.apply_bus_gains()

    public editable function set_bus_volume(bus: int, volume: float) -> void:
        this.mixer.set_bus_volume(bus, volume)
        this.apply_bus_gains()

    public editable function set_bus_muted(bus: int, muted: bool) -> void:
        this.mixer.set_bus_muted(bus, muted)
        this.apply_bus_gains()

    public function bus_volume(bus: int) -> float:
        return this.mixer.bus_volume(bus)

    public function bus_muted(bus: int) -> bool:
        return this.mixer.bus_muted(bus)

    public function effective_bus_gain(bus: int) -> float:
        return this.mixer.effective_bus_gain(bus)

    public editable function set_voice_low_pass(
        voice_handle: handle_mod.Handle[Voice],
        cutoff_hz: float,
    ) -> void:
        let entry = this.voices.get(voice_handle) else:
            return
        var voice = unsafe: read(entry)
        if cutoff_hz <= 0.0:
            voice.low_pass_enabled = false
            voice.low_pass_cutoff = 0.0
        else:
            var cutoff = cutoff_hz
            if cutoff < MIN_FILTER_CUTOFF:
                cutoff = MIN_FILTER_CUTOFF
            if cutoff > MAX_FILTER_CUTOFF:
                cutoff = MAX_FILTER_CUTOFF
            voice.low_pass_enabled = true
            voice.low_pass_cutoff = cutoff
        voice.low_pass_left = 0.0
        voice.low_pass_right = 0.0
        unsafe: read(entry) = voice

    public editable function set_bus_low_pass(bus: int, cutoff_hz: float) -> void:
        if bus < 0 or ptr_uint<-bus >= BUS_STREAM_COUNT:
            return
        let slot = ptr_uint<-bus
        if cutoff_hz <= 0.0:
            this.bus_low_pass_enabled[slot] = false
            this.bus_low_pass_cutoff[slot] = 0.0
        else:
            var cutoff = cutoff_hz
            if cutoff < MIN_FILTER_CUTOFF:
                cutoff = MIN_FILTER_CUTOFF
            if cutoff > MAX_FILTER_CUTOFF:
                cutoff = MAX_FILTER_CUTOFF
            this.bus_low_pass_enabled[slot] = true
            this.bus_low_pass_cutoff[slot] = cutoff
        this.bus_low_pass_left[slot] = 0.0
        this.bus_low_pass_right[slot] = 0.0

    editable function apply_bus_gains() -> void:
        if this.device == 0:
            return
        var bus: ptr_uint = 0
        while bus < BUS_STREAM_COUNT:
            if this.bus_streams[bus] != null:
                let stream = this.bus_streams[bus] else:
                    bus += 1
                    continue
                let gain = this.mixer.effective_bus_gain(int<-bus)
                let _ = sdl.set_audio_stream_gain(stream, gain)
            bus += 1

    public editable function handle_audio_device_event(recording: bool) -> void:
        if not this.ready or this.device == 0 or recording:
            return
        this.refresh_device_format()

    editable function refresh_device_format() -> void:
        var spec = zero[sdl.AudioSpec]
        var ignored_frames: int = 0
        if not sdl.get_audio_device_format(this.device, ptr_of(spec), ptr_of(ignored_frames)):
            return
        if specs_equal(spec, this.device_spec):
            return
        let src_spec = mix_spec()
        var bus: ptr_uint = 0
        while bus < BUS_STREAM_COUNT:
            if this.bus_streams[bus] != null:
                let stream = this.bus_streams[bus] else:
                    bus += 1
                    continue
                let _ = sdl.clear_audio_stream(stream)
                let _ = sdl.set_audio_stream_format(
                    stream,
                    const_ptr_of(src_spec),
                    const_ptr_of(spec),
                )
            bus += 1
        this.device_spec = spec

    editable function cleanup_inactive_voices() -> void:
        var slot: ptr_uint = 0
        while slot < audio_mod.VOICE_CAPACITY:
            let voice_handle = this.slot_handles[slot]
            if voice_handle.raw_id() != 0 and not this.mixer.voices[slot].active:
                let _ = this.voices.remove(voice_handle)
                this.slot_handles[slot] = handle_mod.Handle[Voice].invalid()
            slot += 1

    editable function mix_bus_chunk(bus: int, frame_count: ptr_uint) -> void:
        let float_count = frame_count * 2
        var index: ptr_uint = 0
        while index < float_count:
            this.mix_buffer[index] = 0.0
            index += 1

        var slot: ptr_uint = 0
        while slot < audio_mod.VOICE_CAPACITY:
            let mix_voice = this.mixer.voices[slot]
            if not mix_voice.active or mix_voice.bus != bus:
                slot += 1
                continue
            let voice_handle = this.slot_handles[slot]
            if voice_handle.raw_id() == 0:
                slot += 1
                continue
            let voice_entry = this.voices.get(voice_handle) else:
                this.mixer.stop(slot)
                slot += 1
                continue
            let voice = unsafe: read(voice_entry)
            var source_samples: ptr[float]?= null
            var source_frames: uint = 0
            if voice.use_stream:
                let stream_entry = this.streams.get(voice.stream_handle) else:
                    this.mixer.stop(slot)
                    slot += 1
                    continue
                let stream_data = unsafe: read(stream_entry)
                source_samples = stream_data.samples
                source_frames = stream_data.frame_count
            else:
                let clip_entry = this.clips.get(voice.clip_handle) else:
                    this.mixer.stop(slot)
                    slot += 1
                    continue
                let clip = unsafe: read(clip_entry)
                source_samples = clip.samples
                source_frames = clip.frame_count
            let samples = source_samples else:
                this.mixer.stop(slot)
                slot += 1
                continue
            if source_frames == 0:
                this.mixer.stop(slot)
                slot += 1
                continue

            let gain = mix_voice.gain * mix_voice.fade_gain * voice.position_gain
            let pan = mix_voice.pan
            let left_gain = if pan <= 0.0: gain else: gain * (1.0 - pan)
            let right_gain = if pan >= 0.0: gain else: gain * (1.0 + pan)
            let pitch = double<-mix_voice.pitch
            let frames_double = double<-source_frames
            let last_frame = int<-source_frames - 1
            let use_filter = voice.low_pass_enabled
            let filter_coefficient = if use_filter: low_pass_coefficient(voice.low_pass_cutoff) else: 0.0
            var filter_left = voice.low_pass_left
            var filter_right = voice.low_pass_right
            var cursor = voice.cursor
            var finished = false
            var frame: ptr_uint = 0
            while frame < frame_count:
                if cursor >= frames_double:
                    if voice.looping:
                        cursor = math.mod(cursor, frames_double)
                    else:
                        finished = true
                        break
                let index0 = int<-cursor
                let fraction = float<-(cursor - double<-index0)
                var index1 = index0 + 1
                if index1 > last_frame:
                    index1 = if voice.looping: 0 else: last_frame
                let base0 = ptr_uint<-index0 * 2
                let base1 = ptr_uint<-index1 * 2
                var left = unsafe: read(samples + base0)
                var right = unsafe: read(samples + base0 + 1)
                if fraction > 0.0 and index1 != index0:
                    let next_left = unsafe: read(samples + base1)
                    let next_right = unsafe: read(samples + base1 + 1)
                    left = left + (next_left - left) * fraction
                    right = right + (next_right - right) * fraction
                if use_filter:
                    filter_left = filter_left + (left - filter_left) * filter_coefficient
                    filter_right = filter_right + (right - filter_right) * filter_coefficient
                    left = filter_left
                    right = filter_right
                let out_base = frame * 2
                this.mix_buffer[out_base] = this.mix_buffer[out_base] + left * left_gain
                this.mix_buffer[out_base + 1] = this.mix_buffer[out_base + 1] + right * right_gain
                cursor += pitch
                frame += 1
            unsafe:
                read(voice_entry).cursor = cursor
                if use_filter:
                    read(voice_entry).low_pass_left = filter_left
                    read(voice_entry).low_pass_right = filter_right
            if finished:
                this.mixer.stop(slot)
            slot += 1

        if bus >= 0 and ptr_uint<-bus < BUS_STREAM_COUNT:
            let bus_slot = ptr_uint<-bus
            if this.bus_low_pass_enabled[bus_slot]:
                let coefficient = low_pass_coefficient(this.bus_low_pass_cutoff[bus_slot])
                var bus_left = this.bus_low_pass_left[bus_slot]
                var bus_right = this.bus_low_pass_right[bus_slot]
                var filter_frame: ptr_uint = 0
                while filter_frame < frame_count:
                    let output_base = filter_frame * 2
                    bus_left = bus_left + (this.mix_buffer[output_base] - bus_left) * coefficient
                    bus_right = bus_right + (this.mix_buffer[output_base + 1] - bus_right) * coefficient
                    this.mix_buffer[output_base] = bus_left
                    this.mix_buffer[output_base + 1] = bus_right
                    filter_frame += 1
                this.bus_low_pass_left[bus_slot] = bus_left
                this.bus_low_pass_right[bus_slot] = bus_right

    editable function push_bus_chunk(bus: ptr_uint) -> void:
        this.mix_bus_chunk(int<-bus, MIX_CHUNK_FRAMES)
        let stream = this.bus_streams[bus] else:
            return
        let byte_count = int<-(MIX_CHUNK_FRAMES * 8)
        let _ = sdl.put_audio_stream_data(
            stream,
            unsafe: const_ptr[void]<-ptr_of(this.mix_buffer[0]),
            byte_count,
        )

    public editable function update(dt_sec: float) -> void:
        if not this.ready:
            return
        this.mixer.update(dt_sec)
        this.cleanup_inactive_voices()
        this.apply_bus_gains()
        if this.device == 0:
            if dt_sec <= 0.0:
                return
            var total_frames = ptr_uint<-(double<-dt_sec * double<-MIX_SAMPLE_RATE)
            if total_frames == 0:
                total_frames = 1
            if total_frames > 4096:
                total_frames = 4096
            while total_frames > 0:
                let chunk = if total_frames > MIX_CHUNK_FRAMES: MIX_CHUNK_FRAMES else: total_frames
                var bus: ptr_uint = 0
                while bus < BUS_STREAM_COUNT:
                    this.mix_bus_chunk(int<-bus, chunk)
                    bus += 1
                total_frames -= chunk
            this.cleanup_inactive_voices()
            return
        var bus: ptr_uint = 0
        while bus < BUS_STREAM_COUNT:
            if this.bus_streams[bus] != null:
                let stream = this.bus_streams[bus] else:
                    bus += 1
                    continue
                var guard: int = 0
                while sdl.get_audio_stream_queued(stream) < TARGET_QUEUED_BYTES and guard < 8:
                    this.push_bus_chunk(bus)
                    guard += 1
            bus += 1
        this.cleanup_inactive_voices()
