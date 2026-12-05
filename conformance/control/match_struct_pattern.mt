# Spec: docs/language-manual.md §4.2 Match

variant Entity:
    player(hp: int, position: int)
    enemy

function position_of(e: Entity) -> int:
    match e:
        Entity.player(hp > 0, position):
            return position
        Entity.player:
            return 0
        Entity.enemy:
            return -1

function main() -> int:
    if position_of(Entity.player(hp = 5, position = 3)) != 3:
        return 1
    if position_of(Entity.player(hp = 0, position = 9)) != 0:
        return 2
    if position_of(Entity.enemy) != -1:
        return 3
    return 0
