## Sprite animation: a named clip of atlas frames, and a per-entity player.
##
## `std/` had tweening but no sprite animation at all — no `Clip`, no `Animator`,
## no frame clock.  Every 2D game that wanted a walk cycle would have written one,
## and the three shipped games simply omitted animation.
##
## A clip is a *range* of atlas entries plus a rate, not a list of rectangles: the
## atlas already knows the rectangles, so a clip only needs to name them.
##
##   let walk = sprite.Clip.range("walk", "hero_walk_", 4, 12.0, sprite.LoopMode.loop)
##   walk.flip_x = facing_left
##
##   var anim = sprite.Animator.create(walk)
##   anim.step(dt)                    # advance, clamped to the clip
##   let name = anim.frame_name()     # "hero_walk_2"
##   let src = atlas.rect_for(name) else: ...
##
## The animator holds no texture and no rectangle: it holds a name, so it stays
## valid across an atlas reload, which is what a hot-reload path needs.
import std.str

## What happens at the end of a clip.
public enum LoopMode: ubyte
    loop = 0
    once = 1
    ping_pong = 2

## Wrap to the first frame forever.
## Stop on the last frame and report finished.
## Run forward to the last frame, then backward to the first, forever.
## A contiguous run of atlas frames, `prefix0 .. prefix(count-1)`.
public struct Clip:
    prefix: str
    count: int
    fps: float
    loop_mode: LoopMode
    flip_x: bool


## Frame names are `<prefix><n>`, matching `Atlas.split_grid`'s naming.
## How many frames the clip covers.
## Playback rate in frames per second.
## Draw the sprite mirrored.  Kept on the clip because it is a property of
## the animation as authored (a left-facing walk), not of the animator.
extending Clip:
    public static function range(prefix: str, count: int, fps: float, loop_mode: LoopMode) -> Clip:
        return Clip(prefix = prefix, count = count, fps = fps, loop_mode = loop_mode, flip_x = false)

    public static function still(prefix: str) -> Clip:
        ## A single-frame clip, for an idle pose that shares the drawing path.
        return Clip(prefix = prefix, count = 1, fps = 1.0, loop_mode = LoopMode.once, flip_x = false)

    public function frame_name(index: int) -> str:
        ## The name of frame `index`, clamped into the clip.
        var i = index
        if i < 0:
            i = 0
        if i >= this.count:
            i = this.count - 1
        return f"#{this.prefix}#{i}"

    public function duration() -> float:
        if this.count <= 1 or this.fps <= 0.0:
            return 0.0
        return this.count / this.fps

## Per-entity playback state.  Copy it into a component; it holds no resources.
public struct Animator:
    clip: Clip
    elapsed: float
    frame: int
    finished: bool
    direction: int


## Seconds accumulated within the current frame.
## Current frame index within the clip.
## True once a `once` clip has reached its last frame.
## Direction for ping-pong: 1 forward, -1 backward.
extending Animator:
    public static function create(clip: Clip) -> Animator:
        return Animator(clip = clip, elapsed = 0.0, frame = 0, finished = false, direction = 1)

    public editable function play(clip: Clip) -> void:
        ## Switch clips.  A no-op when the prefix and count already match, so a
        ## state machine that re-asserts "walking" every frame does not restart the
        ## animation.
        if this.clip.prefix.equal(clip.prefix) and this.clip.count == clip.count:
            # Same clip: take the new flags (a flip change is a real state change)
            # but keep the playhead, so turning around mid-stride does not
            # restart the cycle.
            this.clip.flip_x = clip.flip_x
            this.clip.fps = clip.fps
            return
        this.clip = clip
        this.elapsed = 0.0
        this.frame = 0
        this.finished = false
        this.direction = 1

    public editable function step(dt: float) -> int:
        ## Advance by `dt` seconds.  Returns the frame index to draw.
        ##
        ## A clip with a non-positive `fps` does not advance, which makes `still`
        ## clips and a paused game share one code path.
        if this.clip.count <= 1 or this.clip.fps <= 0.0:
            return this.frame
        if this.finished:
            return this.frame
        let frame_time = 1.0 / this.clip.fps
        this.elapsed += dt
        while this.elapsed >= frame_time:
            this.elapsed -= frame_time
            this.advance_one()
            if this.finished:
                break
        return this.frame

    public editable function advance_one() -> void:
        match this.clip.loop_mode:
            LoopMode.once:
                # Advance, and finish on *arriving* at the last frame rather
                # than one step later: a caller that stops stepping when
                # `is_finished()` goes true must not miss the final frame.
                this.frame += 1
                if this.frame >= this.clip.count - 1:
                    this.frame = this.clip.count - 1
                    this.finished = true
            LoopMode.loop:
                this.frame += 1
                if this.frame >= this.clip.count:
                    this.frame = 0
            LoopMode.ping_pong:
                this.frame += this.direction
                if this.frame >= this.clip.count:
                    this.frame = this.clip.count - 2
                    this.direction = -1
                    if this.frame < 0:
                        this.frame = 0
                if this.frame < 0:
                    this.frame = 1
                    this.direction = 1
                    if this.frame >= this.clip.count:
                        this.frame = 0

    public function frame_name() -> str:
        ## The atlas entry name for the current frame.
        return this.clip.frame_name(this.frame)

    public function is_finished() -> bool:
        return this.finished

    public editable function restart() -> void:
        ## Restart from the first frame, keeping the clip.  Used when an animation
        ## should replay on re-entry (a hit flash) rather than resume.
        this.frame = 0
        this.elapsed = 0.0
        this.finished = false
        this.direction = 1

    public function progress() -> float:
        ## Normalised progress through the clip, `[0, 1]`.  Useful for driving a
        ## hitbox or a sound cue from the animation rather than from time.
        if this.clip.count <= 1:
            return if this.finished: 1.0 else: 0.0
        return float<-this.frame / float<-(this.clip.count - 1)
