"""Independent Linux/Isomer builds of the installed package."""

load("@rules_swift//swift:swift.bzl", "swift_binary", "swift_library")

_MODULES = {
    "DatePlanner": ["App", "DatePlannerScreen", "PlannerStore"],
    "FallingVase": ["App", "Countertop"],
    "Game2048": ["App", "Game2048"],
    "HackerNews": ["App", "Feed", "HackerNewsScreen"],
    "LivingRoom": ["App", "Console", "Greenery", "LivingRoom"],
    "LivingTypography": ["App", "LivingTypography"],
    "MapExplorer": ["App", "CityMap", "MapExplorerScreen"],
    "MemeCreator": ["App", "ChoosePhoto", "MemeCreatorScreen"],
    "PocketWatch": ["App", "PocketWatch", "WatchCase", "WatchDial", "WatchTrain"],
    "Pokedex": ["App", "Models", "PokedexScreen"],
    "ScenePlayer": ["DrawingSurface", "MetalViewport", "PlaybackControls", "SceneCanvas", "Shader"],
    "Slalom": ["App", "Course", "SlalomScene"],
}

_SCENE = ["//:ShakerGeometry", "//:ShakerMaterials", "//:ShakerScene"]

_DEPS = {
    "FallingVase": _SCENE + [":ScenePlayer", "//:Destruction", "//:Physics"],
    "LivingRoom": _SCENE + [":ScenePlayer", "//:Furniture", "//:ShakerRendering"],
    "MapExplorer": ["@isomer//:isomer_map_kit"],
    "PocketWatch": _SCENE + [":ScenePlayer", "//:ShakerAnimation"],
    "ScenePlayer": _SCENE + ["//:ShakerRendering", "//:ShakerOffline"],
}

def _files(module):
    return ["installed/" + module + "/" + name + ".swift" for name in _MODULES[module]]

def standalone():
    """Extract the shipped modules once and build each executable separately."""
    swift_binary(
        name = "install",
        srcs = ["InstalledSources.swift"],
        features = ["swift.enable_v6"],
        tags = ["manual"],
        deps = ["//:ShakerWorkspace"],
    )
    native.genrule(
        name = "installed",
        srcs = ["//shared/app:starter_package"],
        outs = [file for module in _MODULES for file in _files(module)],
        cmd = "$(location :install) $(SRCS) $(OUTS)",
        tags = ["manual"],
        tools = [":install"],
    )
    for module in _MODULES:
        rule = swift_library if module == "ScenePlayer" else swift_binary
        rule(
            name = module,
            module_name = module,
            srcs = _files(module),
            copts = ["-parse-as-library"],
            features = ["swift.enable_v6"],
            tags = ["manual"],
            target_compatible_with = ["@platforms//os:linux"],
            deps = ["@isomer//:swift_ui"] + _DEPS.get(module, []),
        )
