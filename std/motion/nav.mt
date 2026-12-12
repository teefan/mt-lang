## Tile-grid navigation: a walkable grid compiled to a graph and searched with
## A*.
##
## `std/graph` has A*; `std/render/tilemap` has the grid and collision.  The
## missing composition is a path over *walkable cells*: a tilemap knows what
## blocks movement but not how to turn a grid into a graph, and a game that
## re-derives it gets the neighbour rules and the cell-to-node mapping wrong.
##
## **Pure.**  ADR-011 keeps raylib out of `std/motion`; the caller fills the grid
## from its tilemap and this module composes `graph.astar`.  No tile id, no
## texture, no GPU call.
##
## **Four neighbours, no diagonals.**  A diagonal step through the corner between
## two blocked cells is the failure a grid path has to rule out; cardinal-only
## movement makes that impossible by construction.  A game that wants diagonals
## can add the edges itself, with its own corner rule.
import std.graph as graph
import std.vec as vec

## A cell coordinate.
@[packed]
public struct Cell:
    x: int
    y: int

## One found route.  `cells` runs from the start cell to the goal cell inclusive;
## a blank/blocked query returns `found = false` and an empty vector.
public struct Path:
    found: bool
    cells: vec.Vec[Cell]

## A walkable grid and its compiled graph.  `walkable` is row-major,
## `width * height` entries; `build` turns it into nodes and cardinal edges.
public struct NavGrid:
    width: int
    height: int
    walkable: vec.Vec[bool]
    graph: graph.DenseGraph[int]
    built: bool


## A grid with every cell blocked.  A caller marks walkable cells and then calls
## `build`; changing the grid after `build` requires another `build`.
public function create(width: int, height: int) -> NavGrid:
    var walkable = vec.Vec[bool].create()
    if width > 0 and height > 0:
        walkable.reserve(ptr_uint<-(width * height))
        var i = 0
        while i < width * height:
            walkable.push(false)
            i += 1
    var builder = graph.Graph[int].create()
    let compiled = builder.compile()
    builder.release()
    return NavGrid(width = width, height = height, walkable = walkable, graph = compiled, built = false)


## A path value a game can hold before its first query.
public function create_path() -> Path:
    return Path(found = false, cells = vec.Vec[Cell].create())


extending NavGrid:
    public editable function release() -> void:
        this.walkable.release()
        this.graph.release()

    public editable function set_walkable(x: int, y: int, value: bool) -> void:
        if x < 0 or y < 0 or x >= this.width or y >= this.height:
            return
        let slot = this.walkable.get(ptr_uint<-(y * this.width + x)) else:
            return
        unsafe:
            read(slot) = value

    public function is_walkable(x: int, y: int) -> bool:
        if x < 0 or y < 0 or x >= this.width or y >= this.height:
            return false
        let slot = this.walkable.get(ptr_uint<-(y * this.width + x)) else:
            return false
        return unsafe: read(slot)

    ## Compile the walkable grid into nodes and undirected cardinal edges.
    ##
    ## Every cell gets a node whose index is the cell index, so A*'s result maps
    ## back to a cell with one division and one modulo.  Blocked cells stay in the
    ## graph isolated rather than shifting every later index.
    public editable function build() -> void:
        this.graph.release()
        var builder = graph.Graph[int].create()
        let total = this.width * this.height
        var i = 0
        while i < total:
            let _ = builder.add_node(i)
            i += 1
        var y = 0
        while y < this.height:
            var x = 0
            while x < this.width:
                if this.is_walkable(x, y):
                    let here = y * this.width + x
                    # Right and down only: each undirected pair is added once.
                    if this.is_walkable(x + 1, y):
                        let right = y * this.width + (x + 1)
                        builder.add_weighted_edge(ptr_uint<-here, ptr_uint<-right, 1.0)
                        builder.add_weighted_edge(ptr_uint<-right, ptr_uint<-here, 1.0)
                    if this.is_walkable(x, y + 1):
                        let below = (y + 1) * this.width + x
                        builder.add_weighted_edge(ptr_uint<-here, ptr_uint<-below, 1.0)
                        builder.add_weighted_edge(ptr_uint<-below, ptr_uint<-here, 1.0)
                x += 1
            y += 1
        this.graph = builder.compile()
        builder.release()
        this.built = true

    ## The shortest cardinal route from `(start_x, start_y)` to `(goal_x, goal_y)`.
    ##
    ## A blocked or out-of-range endpoint, or an unbuilt grid, returns an empty
    ## `Path` rather than snapping to the nearest walkable cell: a caller that
    ## wants snapping should do it where it knows the game's intent.
    public function find_path(start_x: int, start_y: int, goal_x: int, goal_y: int) -> Path:
        var result = create_path()
        if not this.built:
            return result
        if not this.is_walkable(start_x, start_y) or not this.is_walkable(goal_x, goal_y):
            return result
        let width = this.width
        let gx = goal_x
        let gy = goal_y
        let source = ptr_uint<-(start_y * width + start_x)
        let target = ptr_uint<-(goal_y * width + goal_x)
        # The graph API takes a callable; a `proc` captures the query's target
        # so the heuristic is a real Manhattan estimate, not zero.
        var heuristic = proc(node: ptr_uint) -> float:
            let nx = int<-(node % ptr_uint<-width)
            let ny = int<-(node / ptr_uint<-width)
            let dx = if nx > gx: nx - gx else: gx - nx
            let dy = if ny > gy: ny - gy else: gy - ny
            return float<-(dx + dy)
        var raw = this.graph.astar(source, target, heuristic)
        defer:
            raw.release()
        if raw.len() == 0:
            return result
        var i: ptr_uint = 0
        while i < raw.len():
            let node = raw.get(i) else:
                break
            let index = unsafe: read(node)
            result.cells.push(Cell(
                x = int<-(index % ptr_uint<-width),
                y = int<-(index / ptr_uint<-width),
            ))
            i += 1
        result.found = result.cells.len() > 0
        return result


extending Path:
    public function len() -> int:
        return int<-this.cells.len()

    public function at(index: int) -> Option[Cell]:
        if index < 0:
            return Option[Cell].none
        return this.cells.at(ptr_uint<-index)

    public editable function release() -> void:
        this.cells.release()
