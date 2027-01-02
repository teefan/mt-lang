## Facade building the shared read-only fact set for a Snapshot.

import mtc.query.refs as refs_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols


public function build_declaration_facts(snapshot: ref[snapshot_mod.Snapshot]) -> symbols.FactSet:
    return symbols.build_fact_symbols(ref_of(snapshot))


public function build_facts(snapshot: ref[snapshot_mod.Snapshot]) -> symbols.FactSet:
    var facts = build_declaration_facts(ref_of(snapshot))
    refs_mod.populate_fact_edges(ref_of(facts), ref_of(snapshot))
    return facts


public function build_facts_with_external_sources(snapshot: ref[snapshot_mod.Snapshot]) -> symbols.FactSet:
    var facts = build_declaration_facts(ref_of(snapshot))
    refs_mod.populate_fact_edges_including_external(ref_of(facts), ref_of(snapshot))
    return facts
