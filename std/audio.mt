## Fixed-capacity audio mixer state.
##
## This layer owns no device and no sample data; backends translate active
## voices to their native handles.  It provides deterministic bus gains and
## priority-based voice stealing.

public const VOICE_CAPACITY: ptr_uint = 32
public const BUS_CAPACITY: ptr_uint = 8

public struct Voice:
    active: bool
    sound_id: int
    priority: int
    gain: float
    bus: int
    started: uint

public struct Mixer:
    voices: array[Voice, 32]
    buses: array[float, 8]
    master: float
    sequence: uint


extending Mixer:
    public static function create() -> Mixer:
        var mixer = zero[Mixer]
        mixer.master = 1.0
        var i: ptr_uint = 0
        while i < BUS_CAPACITY:
            mixer.buses[i] = 1.0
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
        this.master = volume

    public editable function set_bus_volume(bus: int, volume: float) -> void:
        if bus < 0 or ptr_uint<-bus >= BUS_CAPACITY:
            return
        this.buses[bus] = volume

    public function bus_volume(bus: int) -> float:
        if bus < 0 or ptr_uint<-bus >= BUS_CAPACITY:
            return 0.0
        return this.buses[bus]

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
        this.voices[voice_index] = Voice(
            active = true,
            sound_id = sound_id,
            priority = priority,
            gain = 1.0,
            bus = if bus >= 0 and ptr_uint<-bus < BUS_CAPACITY: bus else: 0,
            started = this.sequence,
        )
        return voice_index

    public editable function stop(voice_index: ptr_uint) -> void:
        if voice_index >= VOICE_CAPACITY:
            return
        this.voices[voice_index].active = false

    public editable function set_voice_gain(voice_index: ptr_uint, gain: float) -> void:
        if voice_index >= VOICE_CAPACITY or not this.voices[voice_index].active:
            return
        this.voices[voice_index].gain = gain

    public function effective_gain(voice_index: ptr_uint) -> float:
        if voice_index >= VOICE_CAPACITY or not this.voices[voice_index].active:
            return 0.0
        let voice = this.voices[voice_index]
        return this.master * this.buses[voice.bus] * voice.gain
