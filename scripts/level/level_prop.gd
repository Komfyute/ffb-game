@abstract
class_name LevelProp
extends Resource
## Something a level places in the world before the drive starts: cones, a
## surface patch, a barrier, a sign. build() adds nodes under `parent`, which the
## runner owns, so everything goes away with the level.

@abstract func build(runner: LevelRunner, parent: Node3D) -> void
