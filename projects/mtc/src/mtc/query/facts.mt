## Facade building the shared read-only fact set for a Snapshot.

import mtc.query.refs as refs_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols


public function build_facts(snapshot: ref[snapshot_mod.Snapshot]) -> symbols.FactSet:
    var facts = symbols.build_fact_symbols(ref_of(snapshot))
    refs_mod.populate_fact_edges(ref_of(facts), ref_of(snapshot))
    return facts
