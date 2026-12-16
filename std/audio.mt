## Fixed-capacity audio mixer state.
##
## This layer owns no device and no sample data; backends translate active
## voices to their native handles.  It provides deterministic bus gains and
## mutes, voice pitch/pan/fade state, and priority-based voice stealing.

public const VOICE_CAPACITY: ptr_uint = 32
public const BUS_CAPACITY: ptr_uint = 8

public const BUS_MASTER: int = 0
public const BUS_SFX: int = 1
public const BUS_MUSIC: int = 2
public const BUS_UI: int = 3
public const BUS_VOICE: int = 4

public const MIN_PITCH: float = 0.01
public const MAX_PITCH: float = 8.0

public struct Voice:
    active: bool
    sound_id: int
    priority: int
    gain: float
    bus: int
    started: uint
    pitch: float
    pan: float
    fade_gain: float
    fading: bool
    fade_elapsed: float
    fade_duration: float
    fade_start: float

public struct Mixer:
    voices: array[Voice, 32]
    buses: array[float, 8]
    bus_mutes: array[bool, 8]
    master: float
    master_muted: bool
    sequence: uint


extending Mixer:
    public static function create() -> Mixer:
        var mixer = zero[Mixer]
        mixer.master = 1.0
        var i: ptr_uint = 0
        while i < BUS_CAPACITY:
            mixer.buses[i] = 1.0
            mixer.bus_mutes[i] = false
            i += 1
        return mixer

    public function active_count() -> ptr_uint:
        var count: ptr_uint = 0
        var i: ptr_uint = 0
        while i < VOICE_CAPACITY:
            if this.voices[i].active:
                count += 1
            i += 1
        return count

    public editable function set_master_volume(volume: float) -> void:
        this.master = if volume < 0.0: 0.0 else: volume

    public function master_volume() -> float:
        return this.master

    public editable function set_master_muted(muted: bool) -> void:
        this.master_muted = muted

    public function is_master_muted() -> bool:
        return this.master_muted

    public editable function set_bus_volume(bus: int, volume: float) -> void:
        let safe_volume = if volume < 0.0: 0.0 else: volume
        if bus == BUS_MASTER:
            this.master = safe_volume
            return
        if bus < 0 or ptr_uint<-bus >= BUS_CAPACITY:
            return
        this.buses[bus] = safe_volume

    public function bus_volume(bus: int) -> float:
        if bus == BUS_MASTER:
            return this.master
        if bus < 0 or ptr_uint<-bus >= BUS_CAPACITY:
            return 0.0
        return this.buses[bus]

    public editable function set_bus_muted(bus: int, muted: bool) -> void:
        if bus == BUS_MASTER:
            this.master_muted = muted
            return
        if bus < 0 or ptr_uint<-bus >= BUS_CAPACITY:
            return
        this.bus_mutes[bus] = muted

    public function bus_muted(bus: int) -> bool:
        if bus == BUS_MASTER:
            return this.master_muted
        if bus < 0 or ptr_uint<-bus >= BUS_CAPACITY:
            return false
        return this.bus_mutes[bus]

    public function effective_bus_gain(bus: int) -> float:
        if bus < 0 or ptr_uint<-bus >= BUS_CAPACITY:
            return 0.0
        if this.master_muted:
            return 0.0
        if bus == BUS_MASTER:
            return this.master
        if this.bus_mutes[bus]:
            return 0.0
        return this.master * this.buses[bus]

    public editable function play(sound_id: int, priority: int, bus: int) -> ptr_uint:
        var voice_index = VOICE_CAPACITY
        var lowest_priority = 0
        var lowest_started = uint<-0
        var i: ptr_uint = 0
        while i < VOICE_CAPACITY:
            if not this.voices[i].active:
                voice_index = i
                break
            if (
                voice_index == VOICE_CAPACITY
                or this.voices[i].priority < lowest_priority
                or (
                    this.voices[i].priority == lowest_priority
                    and this.voices[i].started < lowest_started
                )
            ):
                voice_index = i
                lowest_priority = this.voices[i].priority
                lowest_started = this.voices[i].started
            i += 1

        if voice_index == VOICE_CAPACITY:
            return VOICE_CAPACITY
        if this.voices[voice_index].active and priority < lowest_priority:
            return VOICE_CAPACITY

        this.sequence += 1u
        let bus_id = if bus >= 0 and ptr_uint<-bus < BUS_CAPACITY: bus else: BUS_SFX
        this.voices[voice_index] = Voice(
            active = true,
            sound_id = sound_id,
            priority = priority,
            gain = 1.0,
            bus = bus_id,
            started = this.sequence,
            pitch = 1.0,
            pan = 0.0,
            fade_gain = 1.0,
            fading = false,
            fade_elapsed = 0.0,
            fade_duration = 0.0,
            fade_start = 1.0,
        )
        return voice_index

    public editable function stop(voice_index: ptr_uint) -> void:
        if voice_index >= VOICE_CAPACITY:
            return
        this.voices[voice_index].active = false
        this.voices[voice_index].fading = false

    public editable function set_voice_gain(voice_index: ptr_uint, gain: float) -> void:
        if voice_index >= VOICE_CAPACITY or not this.voices[voice_index].active:
            return
        this.voices[voice_index].gain = if gain < 0.0: 0.0 else: gain

    public editable function set_voice_pitch(voice_index: ptr_uint, pitch: float) -> void:
        if voice_index >= VOICE_CAPACITY or not this.voices[voice_index].active:
            return
        var clamped = pitch
        if clamped < MIN_PITCH:
            clamped = MIN_PITCH
        if clamped > MAX_PITCH:
            clamped = MAX_PITCH
        this.voices[voice_index].pitch = clamped

    public editable function set_voice_pan(voice_index: ptr_uint, pan: float) -> void:
        if voice_index >= VOICE_CAPACITY or not this.voices[voice_index].active:
            return
        var clamped = pan
        if clamped < -1.0:
            clamped = -1.0
        if clamped > 1.0:
            clamped = 1.0
        this.voices[voice_index].pan = clamped

    public editable function fade_out(voice_index: ptr_uint, duration_sec: float) -> void:
        if voice_index >= VOICE_CAPACITY or not this.voices[voice_index].active:
            return
        if duration_sec <= 0.0:
            this.voices[voice_index].fade_gain = 0.0
            this.voices[voice_index].active = false
            this.voices[voice_index].fading = false
            return
        this.voices[voice_index].fading = true
        this.voices[voice_index].fade_elapsed = 0.0
        this.voices[voice_index].fade_duration = duration_sec
        this.voices[voice_index].fade_start = this.voices[voice_index].fade_gain

    public editable function update(dt_sec: float) -> void:
        if dt_sec <= 0.0:
            return
        var i: ptr_uint = 0
        while i < VOICE_CAPACITY:
            if this.voices[i].active and this.voices[i].fading:
                let elapsed = this.voices[i].fade_elapsed + dt_sec
                let duration = this.voices[i].fade_duration
                if elapsed >= duration:
                    this.voices[i].fade_gain = 0.0
                    this.voices[i].fading = false
                    this.voices[i].active = false
                else:
                    let ratio = elapsed / duration
                    this.voices[i].fade_elapsed = elapsed
                    this.voices[i].fade_gain = this.voices[i].fade_start * (1.0 - ratio)
            i += 1

    public function effective_gain(voice_index: ptr_uint) -> float:
        if voice_index >= VOICE_CAPACITY or not this.voices[voice_index].active:
            return 0.0
        let voice = this.voices[voice_index]
        return this.effective_bus_gain(voice.bus) * voice.gain * voice.fade_gain
