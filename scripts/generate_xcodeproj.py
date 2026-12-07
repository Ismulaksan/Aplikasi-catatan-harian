#!/usr/bin/env python3
"""
Generates a clean, deterministic, standards-compliant Xcode project (DayNoteAI.xcodeproj)
containing:
  - DayNoteAI (iOS Application)
  - DayNoteWidgets (WidgetKit Extension embedded in DayNoteAI)
  - DayNoteAITests (Unit & Integration Tests)
  - DayNoteAIUITests (UI Tests)
  - Local Swift Package dependency: Packages/DayNoteCore
"""
import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "ios"
PROJ = ROOT / "DayNoteAI.xcodeproj"


def uid(seed: str) -> str:
    return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()


def collect_files(rel_dir: str, exts=(".swift",)):
    base = ROOT / rel_dir
    files = []
    for p in sorted(base.rglob("*")):
        if p.is_file() and p.suffix in exts:
            files.append(p.relative_to(ROOT).as_posix())
    return files


def generate():
    app_swift = collect_files("DayNoteAI", (".swift",))
    widget_shared = [
        p for p in app_swift
        if p.startswith("DayNoteAI/Data/Models/")
        or p.startswith("DayNoteAI/Intents/")
        or p in (
            "DayNoteAI/Data/Repositories/DayNoteStore.swift",
            "DayNoteAI/Data/Repositories/DocumentProcessor.swift",
            "DayNoteAI/Integrations/NotificationService.swift",
        )
    ]
    widget_swift = collect_files("DayNoteWidgets", (".swift",)) + widget_shared
    unit_swift = collect_files("DayNoteAITests", (".swift",))
    ui_swift = collect_files("DayNoteAIUITests", (".swift",))

    all_file_paths = sorted(set(app_swift + widget_swift + unit_swift + ui_swift + [
        "DayNoteAI/App/Info.plist",
        "DayNoteAI/App/DayNoteAI.entitlements",
        "DayNoteAI/App/PrivacyInfo.xcprivacy",
        "DayNoteAI/Resources/Assets.xcassets",
        "DayNoteWidgets/Info.plist",
        "DayNoteWidgets/DayNoteWidgets.entitlements",
    ]))

    file_refs = {p: uid(f"fileref:{p}") for p in all_file_paths}

    # Build file records
    build_files = []  # (bf_id, file_ref_id, comment, attrs)

    def add_bf(target: str, path: str, attrs: str = ""):
        bf_id = uid(f"bf:{target}:{path}")
        build_files.append((bf_id, file_refs[path], Path(path).name, attrs))
        return bf_id

    app_src_bfs = [add_bf("app", p) for p in app_swift]
    app_res_bfs = [
        add_bf("app_res", "DayNoteAI/Resources/Assets.xcassets"),
        add_bf("app_res", "DayNoteAI/App/PrivacyInfo.xcprivacy"),
    ]
    widget_src_bfs = [add_bf("widget", p) for p in widget_swift]
    unit_src_bfs = [add_bf("unit", p) for p in unit_swift]
    ui_src_bfs = [add_bf("ui", p) for p in ui_swift]

    # Product refs
    prod_app = uid("product:DayNoteAI.app")
    prod_widget = uid("product:DayNoteWidgets.appex")
    prod_unit = uid("product:DayNoteAITests.xctest")
    prod_ui = uid("product:DayNoteAIUITests.xctest")

    # Package refs
    pkg_local_ref = uid("pkgref:DayNoteCore")
    pkg_prod_app = uid("pkgprod:app:DayNoteCore")
    pkg_prod_widget = uid("pkgprod:widget:DayNoteCore")
    pkg_prod_unit = uid("pkgprod:unit:DayNoteCore")
    bf_pkg_app = uid("bf:pkg:app:DayNoteCore")
    bf_pkg_widget = uid("bf:pkg:widget:DayNoteCore")
    bf_pkg_unit = uid("bf:pkg:unit:DayNoteCore")
    bf_embed_widget = uid("bf:embed:widget")

    # Targets
    t_app = uid("target:DayNoteAI")
    t_widget = uid("target:DayNoteWidgets")
    t_unit = uid("target:DayNoteAITests")
    t_ui = uid("target:DayNoteAIUITests")

    # Phases
    p_app_src = uid("phase:app:src")
    p_app_fw = uid("phase:app:fw")
    p_app_res = uid("phase:app:res")
    p_app_embed = uid("phase:app:embed")
    p_widget_src = uid("phase:widget:src")
    p_widget_fw = uid("phase:widget:fw")
    p_unit_src = uid("phase:unit:src")
    p_unit_fw = uid("phase:unit:fw")
    p_ui_src = uid("phase:ui:src")
    p_ui_fw = uid("phase:ui:fw")

    # Dependencies
    dep_app_widget = uid("dep:app:widget")
    proxy_widget = uid("proxy:widget")
    dep_unit_app = uid("dep:unit:app")
    proxy_app_unit = uid("proxy:app:unit")
    dep_ui_app = uid("dep:ui:app")
    proxy_app_ui = uid("proxy:app:ui")

    # Groups
    g_root = uid("group:root")
    g_products = uid("group:products")
    g_app = uid("group:DayNoteAI")
    g_widget = uid("group:DayNoteWidgets")
    g_unit = uid("group:DayNoteAITests")
    g_ui = uid("group:DayNoteAIUITests")

    # Configs
    proj_id = uid("project:DayNoteAI")
    cl_proj = uid("cl:proj")
    cl_app = uid("cl:app")
    cl_widget = uid("cl:widget")
    cl_unit = uid("cl:unit")
    cl_ui = uid("cl:ui")

    def file_type(p: str) -> str:
        if p.endswith(".swift"):
            return "sourcecode.swift"
        if p.endswith(".plist"):
            return "text.plist.xml"
        if p.endswith(".entitlements"):
            return "text.plist.entitlements"
        if p.endswith(".xcprivacy"):
            return "text.xml"
        if p.endswith(".xcassets"):
            return "folder.assetcatalog"
        return "file"

    lines = [
        "// !$*UTF8*$!",
        "{",
        "\tarchiveVersion = 1;",
        "\tclasses = {};",
        "\tobjectVersion = 56;",
        "\tobjects = {",
        "",
        "/* Begin PBXBuildFile section */",
    ]

    for bf_id, fref, name, attrs in build_files:
        attr_str = f" settings = {{{attrs}}};" if attrs else ""
        lines.append(f"\t\t{bf_id} /* {name} */ = {{isa = PBXBuildFile; fileRef = {fref} /* {name} */;{attr_str} }};")

    lines.append(f"\t\t{bf_pkg_app} /* DayNoteCore in Frameworks */ = {{isa = PBXBuildFile; productRef = {pkg_prod_app} /* DayNoteCore */; }};")
    lines.append(f"\t\t{bf_pkg_widget} /* DayNoteCore in Frameworks */ = {{isa = PBXBuildFile; productRef = {pkg_prod_widget} /* DayNoteCore */; }};")
    lines.append(f"\t\t{bf_pkg_unit} /* DayNoteCore in Frameworks */ = {{isa = PBXBuildFile; productRef = {pkg_prod_unit} /* DayNoteCore */; }};")
    lines.append(f"\t\t{bf_embed_widget} /* DayNoteWidgets.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {prod_widget} /* DayNoteWidgets.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};")
    lines.append("/* End PBXBuildFile section */\n")

    lines.append("/* Begin PBXContainerItemProxy section */")
    for pid, tid, name in [
        (proxy_widget, t_widget, "DayNoteWidgets"),
        (proxy_app_unit, t_app, "DayNoteAI"),
        (proxy_app_ui, t_app, "DayNoteAI"),
    ]:
        lines.append(f"\t\t{pid} /* PBXContainerItemProxy */ = {{")
        lines.append("\t\t\tisa = PBXContainerItemProxy;")
        lines.append(f"\t\t\tcontainerPortal = {proj_id} /* Project object */;")
        lines.append("\t\t\tproxyType = 1;")
        lines.append(f"\t\t\tremoteGlobalIDString = {tid};")
        lines.append(f"\t\t\tremoteInfo = {name};")
        lines.append("\t\t};")
    lines.append("/* End PBXContainerItemProxy section */\n")

    lines.append("/* Begin PBXCopyFilesBuildPhase section */")
    lines.append(f"\t\t{p_app_embed} /* Embed Foundation Extensions */ = {{")
    lines.append("\t\t\tisa = PBXCopyFilesBuildPhase;")
    lines.append("\t\t\tbuildActionMask = 2147483647;")
    lines.append('\t\t\tdstPath = "";')
    lines.append("\t\t\tdstSubfolderSpec = 13;")
    lines.append(f"\t\t\tfiles = (\n\t\t\t\t{bf_embed_widget} /* DayNoteWidgets.appex in Embed Foundation Extensions */,\n\t\t\t);")
    lines.append('\t\t\tname = "Embed Foundation Extensions";')
    lines.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    lines.append("\t\t};")
    lines.append("/* End PBXCopyFilesBuildPhase section */\n")

    lines.append("/* Begin PBXFileReference section */")
    for p in all_file_paths:
        fref = file_refs[p]
        name = Path(p).name
        lines.append(f'\t\t{fref} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {file_type(p)}; name = "{name}"; path = "{p}"; sourceTree = SOURCE_ROOT; }};')
    lines.append(f'\t\t{prod_app} /* DayNoteAI.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = DayNoteAI.app; sourceTree = BUILT_PRODUCTS_DIR; }};')
    lines.append(f'\t\t{prod_widget} /* DayNoteWidgets.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = DayNoteWidgets.appex; sourceTree = BUILT_PRODUCTS_DIR; }};')
    lines.append(f'\t\t{prod_unit} /* DayNoteAITests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = DayNoteAITests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};')
    lines.append(f'\t\t{prod_ui} /* DayNoteAIUITests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = DayNoteAIUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};')
    lines.append("/* End PBXFileReference section */\n")

    lines.append("/* Begin PBXFrameworksBuildPhase section */")
    for pid, bfs in [
        (p_app_fw, [bf_pkg_app]),
        (p_widget_fw, [bf_pkg_widget]),
        (p_unit_fw, [bf_pkg_unit]),
        (p_ui_fw, []),
    ]:
        f_list = "".join(f"\t\t\t\t{b},\n" for b in bfs)
        lines.append(f"\t\t{pid} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n{f_list}\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};")
    lines.append("/* End PBXFrameworksBuildPhase section */\n")

    def group_block(gid, name, children):
        ch = "".join(f"\t\t\t\t{c},\n" for c in children)
        n = f'\t\t\tname = "{name}";\n' if name else ""
        return f"\t\t{gid} = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n{ch}\t\t\t);\n{n}\t\t\tsourceTree = \"<group>\";\n\t\t}};"

    lines.append("/* Begin PBXGroup section */")
    lines.append(group_block(g_root, None, [g_app, g_widget, g_unit, g_ui, g_products]))
    lines.append(group_block(g_products, "Products", [prod_app, prod_widget, prod_unit, prod_ui]))
    lines.append(group_block(g_app, "DayNoteAI", [file_refs[p] for p in all_file_paths if p.startswith("DayNoteAI/")]))
    lines.append(group_block(g_widget, "DayNoteWidgets", [file_refs[p] for p in all_file_paths if p.startswith("DayNoteWidgets/")]))
    lines.append(group_block(g_unit, "DayNoteAITests", [file_refs[p] for p in unit_swift]))
    lines.append(group_block(g_ui, "DayNoteAIUITests", [file_refs[p] for p in ui_swift]))
    lines.append("/* End PBXGroup section */\n")

    lines.append("/* Begin PBXNativeTarget section */")
    targets = [
        (t_app, "DayNoteAI", "com.apple.product-type.application", prod_app, cl_app, [p_app_src, p_app_fw, p_app_res, p_app_embed], [dep_app_widget], [pkg_prod_app]),
        (t_widget, "DayNoteWidgets", "com.apple.product-type.app-extension", prod_widget, cl_widget, [p_widget_src, p_widget_fw], [], [pkg_prod_widget]),
        (t_unit, "DayNoteAITests", "com.apple.product-type.bundle.unit-test", prod_unit, cl_unit, [p_unit_src, p_unit_fw], [dep_unit_app], [pkg_prod_unit]),
        (t_ui, "DayNoteAIUITests", "com.apple.product-type.bundle.ui-testing", prod_ui, cl_ui, [p_ui_src, p_ui_fw], [dep_ui_app], []),
    ]
    for tid, name, ptype, pref, clid, phases, deps, pkgs in targets:
        ph = "".join(f"\t\t\t\t{p},\n" for p in phases)
        dp = "".join(f"\t\t\t\t{d},\n" for d in deps)
        pk = "".join(f"\t\t\t\t{p},\n" for p in pkgs)
        lines.append(
            f'\t\t{tid} /* {name} */ = {{\n'
            f'\t\t\tisa = PBXNativeTarget;\n'
            f'\t\t\tbuildConfigurationList = {clid};\n'
            f'\t\t\tbuildPhases = (\n{ph}\t\t\t);\n'
            f'\t\t\tbuildRules = ();\n'
            f'\t\t\tdependencies = (\n{dp}\t\t\t);\n'
            f'\t\t\tname = {name};\n'
            f'\t\t\tpackageProductDependencies = (\n{pk}\t\t\t);\n'
            f'\t\t\tproductName = {name};\n'
            f'\t\t\tproductReference = {pref};\n'
            f'\t\t\tproductType = "{ptype}";\n'
            f'\t\t}};'
        )
    lines.append("/* End PBXNativeTarget section */\n")

    lines.append("/* Begin PBXProject section */")
    lines.append(
        f'\t\t{proj_id} /* Project object */ = {{\n'
        f'\t\t\tisa = PBXProject;\n'
        f'\t\t\tattributes = {{ BuildIndependentTargetsInParallel = 1; LastSwiftUpdateCheck = 1600; LastUpgradeCheck = 1600; TargetAttributes = {{ {t_ui} = {{ TestTargetID = {t_app}; }}; }}; }};\n'
        f'\t\t\tbuildConfigurationList = {cl_proj};\n'
        f'\t\t\tcompatibilityVersion = "Xcode 15.0";\n'
        f'\t\t\tdevelopmentRegion = en;\n'
        f'\t\t\thasScannedForEncodings = 0;\n'
        f'\t\t\tknownRegions = (en, id, Base);\n'
        f'\t\t\tmainGroup = {g_root};\n'
        f'\t\t\tpackageReferences = (\n\t\t\t\t{pkg_local_ref} /* XCLocalSwiftPackageReference "Packages/DayNoteCore" */,\n\t\t\t);\n'
        f'\t\t\tproductRefGroup = {g_products};\n'
        f'\t\t\tprojectDirPath = "";\n'
        f'\t\t\tprojectRoot = "";\n'
        f'\t\t\ttargets = (\n\t\t\t\t{t_app},\n\t\t\t\t{t_widget},\n\t\t\t\t{t_unit},\n\t\t\t\t{t_ui},\n\t\t\t);\n'
        f'\t\t}};'
    )
    lines.append("/* End PBXProject section */\n")

    lines.append("/* Begin PBXResourcesBuildPhase section */")
    res_list = "".join(f"\t\t\t\t{b},\n" for b in app_res_bfs)
    lines.append(f"\t\t{p_app_res} /* Resources */ = {{\n\t\t\tisa = PBXResourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n{res_list}\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};")
    lines.append("/* End PBXResourcesBuildPhase section */\n")

    lines.append("/* Begin PBXSourcesBuildPhase section */")
    for pid, bfs in [
        (p_app_src, app_src_bfs),
        (p_widget_src, widget_src_bfs),
        (p_unit_src, unit_src_bfs),
        (p_ui_src, ui_src_bfs),
    ]:
        s_list = "".join(f"\t\t\t\t{b},\n" for b in bfs)
        lines.append(f"\t\t{pid} /* Sources */ = {{\n\t\t\tisa = PBXSourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n{s_list}\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};")
    lines.append("/* End PBXSourcesBuildPhase section */\n")

    lines.append("/* Begin PBXTargetDependency section */")
    for did, tid, pid in [
        (dep_app_widget, t_widget, proxy_widget),
        (dep_unit_app, t_app, proxy_app_unit),
        (dep_ui_app, t_app, proxy_app_ui),
    ]:
        lines.append(f"\t\t{did} = {{isa = PBXTargetDependency; target = {tid}; targetProxy = {pid}; }};")
    lines.append("/* End PBXTargetDependency section */\n")

    # Build Configurations
    def cfg_block(cid, name, settings):
        kv = "".join(f'\t\t\t\t{k} = "{v}";\n' for k, v in settings.items())
        return f"\t\t{cid} /* {name} */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{kv}\t\t\t}};\n\t\t\tname = {name};\n\t\t}};"

    base_proj = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ENABLE_MODULES": "YES",
        "CURRENT_PROJECT_VERSION": "1",
        "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
        "IPHONEOS_DEPLOYMENT_TARGET": "18.0",
        "MARKETING_VERSION": "1.0.0",
        "SDKROOT": "iphoneos",
        "SWIFT_VERSION": "5.9",
        "TARGETED_DEVICE_FAMILY": "1,2",
    }
    app_cfg = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_ENTITLEMENTS": "DayNoteAI/App/DayNoteAI.entitlements",
        "CODE_SIGN_STYLE": "Automatic",
        "INFOPLIST_FILE": "DayNoteAI/App/Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks",
        "PRODUCT_BUNDLE_IDENTIFIER": "ai.daynote.app",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SWIFT_EMIT_LOC_STRINGS": "YES",
    }
    widget_cfg = {
        "CODE_SIGN_ENTITLEMENTS": "DayNoteWidgets/DayNoteWidgets.entitlements",
        "CODE_SIGN_STYLE": "Automatic",
        "INFOPLIST_FILE": "DayNoteWidgets/Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks",
        "PRODUCT_BUNDLE_IDENTIFIER": "ai.daynote.app.widgets",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SKIP_INSTALL": "YES",
    }
    unit_cfg = {
        "BUNDLE_LOADER": "$(TEST_HOST)",
        "CODE_SIGN_STYLE": "Automatic",
        "GENERATE_INFOPLIST_FILE": "YES",
        "PRODUCT_BUNDLE_IDENTIFIER": "ai.daynote.app.tests",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/DayNoteAI.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/DayNoteAI",
    }
    ui_cfg = {
        "CODE_SIGN_STYLE": "Automatic",
        "GENERATE_INFOPLIST_FILE": "YES",
        "PRODUCT_BUNDLE_IDENTIFIER": "ai.daynote.app.uitests",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "TEST_TARGET_NAME": "DayNoteAI",
    }

    lines.append("/* Begin XCBuildConfiguration section */")
    cl_pairs = [
        (cl_proj, "proj", base_proj),
        (cl_app, "app", app_cfg),
        (cl_widget, "widget", widget_cfg),
        (cl_unit, "unit", unit_cfg),
        (cl_ui, "ui", ui_cfg),
    ]
    for _, key, st in cl_pairs:
        dbg = dict(st)
        rel = dict(st)
        if key == "proj":
            dbg["SWIFT_OPTIMIZATION_LEVEL"] = "-Onone"
            dbg["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG"
            rel["SWIFT_OPTIMIZATION_LEVEL"] = "-O"
            rel["VALIDATE_PRODUCT"] = "YES"
        lines.append(cfg_block(uid(f"cfg:{key}:Debug"), "Debug", dbg))
        lines.append(cfg_block(uid(f"cfg:{key}:Release"), "Release", rel))
    lines.append("/* End XCBuildConfiguration section */\n")

    lines.append("/* Begin XCConfigurationList section */")
    for clid, key, _ in cl_pairs:
        d_id = uid(f"cfg:{key}:Debug")
        r_id = uid(f"cfg:{key}:Release")
        lines.append(f"\t\t{clid} = {{\n\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n\t\t\t\t{d_id} /* Debug */,\n\t\t\t\t{r_id} /* Release */,\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t}};")
    lines.append("/* End XCConfigurationList section */\n")

    lines.append("/* Begin XCLocalSwiftPackageReference section */")
    lines.append(f'\t\t{pkg_local_ref} /* XCLocalSwiftPackageReference "Packages/DayNoteCore" */ = {{isa = XCLocalSwiftPackageReference; relativePath = Packages/DayNoteCore; }};')
    lines.append("/* End XCLocalSwiftPackageReference section */\n")

    lines.append("/* Begin XCSwiftPackageProductDependency section */")
    for ppid in [pkg_prod_app, pkg_prod_widget, pkg_prod_unit]:
        lines.append(f'\t\t{ppid} /* DayNoteCore */ = {{isa = XCSwiftPackageProductDependency; package = {pkg_local_ref}; productName = DayNoteCore; }};')
    lines.append("/* End XCSwiftPackageProductDependency section */")

    lines.append("\t};")
    lines.append(f"\trootObject = {proj_id} /* Project object */;")
    lines.append("}")

    PROJ.mkdir(parents=True, exist_ok=True)
    (PROJ / "project.pbxproj").write_text("\n".join(lines) + "\n", encoding="utf-8")

    # Shared Scheme
    scheme_dir = PROJ / "xcshareddata" / "xcschemes"
    scheme_dir.mkdir(parents=True, exist_ok=True)
    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.7">
   <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{t_app}" BuildableName="DayNoteAI.app" BlueprintName="DayNoteAI" ReferencedContainer="container:DayNoteAI.xcodeproj"/>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
      <Testables>
         <TestableReference skipped="NO">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{t_unit}" BuildableName="DayNoteAITests.xctest" BlueprintName="DayNoteAITests" ReferencedContainer="container:DayNoteAI.xcodeproj"/>
         </TestableReference>
         <TestableReference skipped="NO">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{t_ui}" BuildableName="DayNoteAIUITests.xctest" BlueprintName="DayNoteAIUITests" ReferencedContainer="container:DayNoteAI.xcodeproj"/>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{t_app}" BuildableName="DayNoteAI.app" BlueprintName="DayNoteAI" ReferencedContainer="container:DayNoteAI.xcodeproj"/>
      </BuildableProductRunnable>
   </LaunchAction>
</Scheme>
"""
    (scheme_dir / "DayNoteAI.xcscheme").write_text(scheme_xml, encoding="utf-8")
    print(f"Generated {PROJ / 'project.pbxproj'} ({len(app_swift)} app Swift files, {len(widget_swift)} widget Swift files)")


if __name__ == "__main__":
    generate()
