#!/usr/bin/env python3
"""
Erzeugt deterministisch ein valides Xcode-16-Projekt (OllamaCompanion.xcodeproj)
mit zwei nativen Targets (`OllamaCompanionCore` Static Library + `OllamaCompanion` iOS 17+ App),
`PrivacyInfo.xcprivacy`, `Info.plist` und `libsqlite3.tbd` (ohne Package.swift-Selbstreferenz-Konflikt).
"""
import hashlib
import pathlib
import sys


def pbx_id(seed: str) -> str:
    return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()


def main() -> int:
    root = pathlib.Path(__file__).resolve().parent.parent
    core_sources_root = root / "Sources" / "OllamaCompanionCore"
    ios_sources_root = root / "Sources" / "OllamaCompanionIOS"
    info_plist = root / "Config" / "Info.plist"
    privacy_manifest = root / "Config" / "PrivacyInfo.xcprivacy"

    if not core_sources_root.is_dir() or not ios_sources_root.is_dir():
        print("FEHLER: Sources/OllamaCompanionCore oder Sources/OllamaCompanionIOS fehlt.", file=sys.stderr)
        return 1
    if not info_plist.is_file() or not privacy_manifest.is_file():
        print("FEHLER: Config/Info.plist oder Config/PrivacyInfo.xcprivacy fehlt.", file=sys.stderr)
        return 1

    core_files = sorted(core_sources_root.rglob("*.swift"))
    ios_files = sorted(ios_sources_root.rglob("*.swift"))
    if not core_files or not ios_files:
        print("FEHLER: Keine Swift-Quelldateien gefunden.", file=sys.stderr)
        return 1

    proj_dir = root / "OllamaCompanion.xcodeproj"
    scheme_dir = proj_dir / "xcshareddata" / "xcschemes"
    scheme_dir.mkdir(parents=True, exist_ok=True)

    project_obj_id = pbx_id("PBXProject:OllamaCompanion")
    main_group_id = pbx_id("PBXGroup:Main")
    core_group_id = pbx_id("PBXGroup:CoreSources")
    ios_group_id = pbx_id("PBXGroup:IOSSources")
    config_group_id = pbx_id("PBXGroup:Config")
    products_group_id = pbx_id("PBXGroup:Products")
    frameworks_group_id = pbx_id("PBXGroup:Frameworks")

    core_target_id = pbx_id("PBXNativeTarget:OllamaCompanionCore")
    core_product_id = pbx_id("PBXFileReference:libOllamaCompanionCore.a")
    core_sources_phase_id = pbx_id("PBXSourcesBuildPhase:Core")
    core_frameworks_phase_id = pbx_id("PBXFrameworksBuildPhase:Core")

    app_target_id = pbx_id("PBXNativeTarget:OllamaCompanion")
    app_product_id = pbx_id("PBXFileReference:OllamaCompanion.app")
    app_sources_phase_id = pbx_id("PBXSourcesBuildPhase:App")
    app_frameworks_phase_id = pbx_id("PBXFrameworksBuildPhase:App")
    app_resources_phase_id = pbx_id("PBXResourcesBuildPhase:App")

    target_proxy_id = pbx_id("PBXContainerItemProxy:CoreDep")
    target_dep_id = pbx_id("PBXTargetDependency:CoreDep")

    sqlite_file_id = pbx_id("PBXFileReference:libsqlite3.tbd")
    sqlite_core_build_id = pbx_id("PBXBuildFile:Core:libsqlite3.tbd")
    sqlite_app_build_id = pbx_id("PBXBuildFile:App:libsqlite3.tbd")
    core_in_app_build_id = pbx_id("PBXBuildFile:App:libOllamaCompanionCore.a")

    privacy_file_id = pbx_id("PBXFileReference:PrivacyInfo.xcprivacy")
    privacy_build_id = pbx_id("PBXBuildFile:PrivacyInfo.xcprivacy")
    info_file_id = pbx_id("PBXFileReference:Info.plist")

    proj_cfg_list_id = pbx_id("XCConfigurationList:Project")
    proj_debug_id = pbx_id("XCBuildConfiguration:Project:Debug")
    proj_release_id = pbx_id("XCBuildConfiguration:Project:Release")

    core_cfg_list_id = pbx_id("XCConfigurationList:CoreTarget")
    core_debug_id = pbx_id("XCBuildConfiguration:CoreTarget:Debug")
    core_release_id = pbx_id("XCBuildConfiguration:CoreTarget:Release")

    app_cfg_list_id = pbx_id("XCConfigurationList:AppTarget")
    app_debug_id = pbx_id("XCBuildConfiguration:AppTarget:Debug")
    app_release_id = pbx_id("XCBuildConfiguration:AppTarget:Release")

    file_ref_entries = []
    build_file_entries = []
    core_ref_ids = []
    core_build_ids = []
    ios_ref_ids = []
    ios_build_ids = []

    for sf in core_files:
        rel = sf.relative_to(root).as_posix()
        f_id = pbx_id(f"PBXFileReference:{rel}")
        b_id = pbx_id(f"PBXBuildFile:Core:{rel}")
        core_ref_ids.append((f_id, sf.name))
        core_build_ids.append((b_id, sf.name))
        file_ref_entries.append(
            f'\t\t{f_id} /* {sf.name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = "{sf.name}"; path = "{rel}"; sourceTree = "<group>"; }};'
        )
        build_file_entries.append(
            f"\t\t{b_id} /* {sf.name} in Sources */ = {{isa = PBXBuildFile; fileRef = {f_id} /* {sf.name} */; }};"
        )

    for sf in ios_files:
        rel = sf.relative_to(root).as_posix()
        f_id = pbx_id(f"PBXFileReference:{rel}")
        b_id = pbx_id(f"PBXBuildFile:App:{rel}")
        ios_ref_ids.append((f_id, sf.name))
        ios_build_ids.append((b_id, sf.name))
        file_ref_entries.append(
            f'\t\t{f_id} /* {sf.name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = "{sf.name}"; path = "{rel}"; sourceTree = "<group>"; }};'
        )
        build_file_entries.append(
            f"\t\t{b_id} /* {sf.name} in Sources */ = {{isa = PBXBuildFile; fileRef = {f_id} /* {sf.name} */; }};"
        )

    file_ref_entries.extend([
        f'\t\t{core_product_id} /* libOllamaCompanionCore.a */ = {{isa = PBXFileReference; explicitFileType = archive.ar; includeInIndex = 0; path = libOllamaCompanionCore.a; sourceTree = BUILT_PRODUCTS_DIR; }};',
        f'\t\t{app_product_id} /* OllamaCompanion.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = OllamaCompanion.app; sourceTree = BUILT_PRODUCTS_DIR; }};',
        f'\t\t{sqlite_file_id} /* libsqlite3.tbd */ = {{isa = PBXFileReference; lastKnownFileType = "sourcecode.text-based-dylib-definition"; name = libsqlite3.tbd; path = usr/lib/libsqlite3.tbd; sourceTree = SDKROOT; }};',
        f'\t\t{privacy_file_id} /* PrivacyInfo.xcprivacy */ = {{isa = PBXFileReference; lastKnownFileType = text.xml; name = PrivacyInfo.xcprivacy; path = Config/PrivacyInfo.xcprivacy; sourceTree = "<group>"; }};',
        f'\t\t{info_file_id} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; name = Info.plist; path = Config/Info.plist; sourceTree = "<group>"; }};',
    ])

    build_file_entries.extend([
        f"\t\t{sqlite_core_build_id} /* libsqlite3.tbd in Frameworks */ = {{isa = PBXBuildFile; fileRef = {sqlite_file_id} /* libsqlite3.tbd */; }};",
        f"\t\t{core_in_app_build_id} /* libOllamaCompanionCore.a in Frameworks */ = {{isa = PBXBuildFile; fileRef = {core_product_id} /* libOllamaCompanionCore.a */; }};",
        f"\t\t{sqlite_app_build_id} /* libsqlite3.tbd in Frameworks */ = {{isa = PBXBuildFile; fileRef = {sqlite_file_id} /* libsqlite3.tbd */; }};",
        f"\t\t{privacy_build_id} /* PrivacyInfo.xcprivacy in Resources */ = {{isa = PBXBuildFile; fileRef = {privacy_file_id} /* PrivacyInfo.xcprivacy */; }};",
    ])

    core_group_children = ",\n".join(f"\t\t\t\t{fid} /* {name} */" for fid, name in core_ref_ids)
    ios_group_children = ",\n".join(f"\t\t\t\t{fid} /* {name} */" for fid, name in ios_ref_ids)
    core_sources_files = ",\n".join(f"\t\t\t\t{bid} /* {name} in Sources */" for bid, name in core_build_ids)
    ios_sources_files = ",\n".join(f"\t\t\t\t{bid} /* {name} in Sources */" for bid, name in ios_build_ids)

    pbxproj = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_file_entries)}
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
\t\t{target_proxy_id} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {project_obj_id} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {core_target_id};
\t\t\tremoteInfo = OllamaCompanionCore;
\t\t}};
/* End PBXContainerItemProxy section */

/* Begin PBXFileReference section */
{chr(10).join(file_ref_entries)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t{core_frameworks_phase_id} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{sqlite_core_build_id} /* libsqlite3.tbd in Frameworks */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{app_frameworks_phase_id} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{core_in_app_build_id} /* libOllamaCompanionCore.a in Frameworks */,
\t\t\t\t{sqlite_app_build_id} /* libsqlite3.tbd in Frameworks */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{main_group_id} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{core_group_id} /* OllamaCompanionCore */,
\t\t\t\t{ios_group_id} /* OllamaCompanionIOS */,
\t\t\t\t{config_group_id} /* Config */,
\t\t\t\t{frameworks_group_id} /* Frameworks */,
\t\t\t\t{products_group_id} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{core_group_id} /* OllamaCompanionCore */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{core_group_children},
\t\t\t);
\t\t\tname = OllamaCompanionCore;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{ios_group_id} /* OllamaCompanionIOS */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{ios_group_children},
\t\t\t);
\t\t\tname = OllamaCompanionIOS;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{config_group_id} /* Config */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{info_file_id} /* Info.plist */,
\t\t\t\t{privacy_file_id} /* PrivacyInfo.xcprivacy */,
\t\t\t);
\t\t\tname = Config;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{frameworks_group_id} /* Frameworks */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{sqlite_file_id} /* libsqlite3.tbd */,
\t\t\t);
\t\t\tname = Frameworks;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{products_group_id} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{core_product_id} /* libOllamaCompanionCore.a */,
\t\t\t\t{app_product_id} /* OllamaCompanion.app */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{core_target_id} /* OllamaCompanionCore */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {core_cfg_list_id} /* Build configuration list for PBXNativeTarget "OllamaCompanionCore" */;
\t\t\tbuildPhases = (
\t\t\t\t{core_sources_phase_id} /* Sources */,
\t\t\t\t{core_frameworks_phase_id} /* Frameworks */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = OllamaCompanionCore;
\t\t\tproductName = OllamaCompanionCore;
\t\t\tproductReference = {core_product_id} /* libOllamaCompanionCore.a */;
\t\t\tproductType = "com.apple.product-type.library.static";
\t\t}};
\t\t{app_target_id} /* OllamaCompanion */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {app_cfg_list_id} /* Build configuration list for PBXNativeTarget "OllamaCompanion" */;
\t\t\tbuildPhases = (
\t\t\t\t{app_sources_phase_id} /* Sources */,
\t\t\t\t{app_frameworks_phase_id} /* Frameworks */,
\t\t\t\t{app_resources_phase_id} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{target_dep_id} /* PBXTargetDependency */,
\t\t\t);
\t\t\tname = OllamaCompanion;
\t\t\tproductName = OllamaCompanion;
\t\t\tproductReference = {app_product_id} /* OllamaCompanion.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{project_obj_id} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t}};
\t\t\tbuildConfigurationList = {proj_cfg_list_id} /* Build configuration list for PBXProject "OllamaCompanion" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = de;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\tde,
\t\t\t\ten,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {main_group_id};
\t\t\tproductRefGroup = {products_group_id} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{core_target_id} /* OllamaCompanionCore */,
\t\t\t\t{app_target_id} /* OllamaCompanion */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t{app_resources_phase_id} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{privacy_build_id} /* PrivacyInfo.xcprivacy in Resources */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t{core_sources_phase_id} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{core_sources_files},
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{app_sources_phase_id} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{ios_sources_files},
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
\t\t{target_dep_id} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {core_target_id} /* OllamaCompanionCore */;
\t\t\ttargetProxy = {target_proxy_id} /* PBXContainerItemProxy */;
\t\t}};
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
\t\t{proj_debug_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tENABLE_USER_SCRIPT_SANDBOXING = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{proj_release_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tENABLE_USER_SCRIPT_SANDBOXING = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-O";
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{core_debug_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tDEFINES_MODULE = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tPRODUCT_MODULE_NAME = OllamaCompanionCore;
\t\t\t\tPRODUCT_NAME = OllamaCompanionCore;
\t\t\t\tSKIP_INSTALL = YES;
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{core_release_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tDEFINES_MODULE = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tPRODUCT_MODULE_NAME = OllamaCompanionCore;
\t\t\t\tPRODUCT_NAME = OllamaCompanionCore;
\t\t\t\tSKIP_INSTALL = YES;
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{app_debug_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tCODE_SIGNING_ALLOWED = NO;
\t\t\t\tCODE_SIGNING_REQUIRED = NO;
\t\t\t\tCODE_SIGN_IDENTITY = "";
\t\t\t\tINFOPLIST_FILE = Config/Info.plist;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks";
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = de.localai.ollamacompanion.ios;
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{app_release_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tCODE_SIGNING_ALLOWED = NO;
\t\t\t\tCODE_SIGNING_REQUIRED = NO;
\t\t\t\tCODE_SIGN_IDENTITY = "";
\t\t\t\tINFOPLIST_FILE = Config/Info.plist;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks";
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = de.localai.ollamacompanion.ios;
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Release;
\t\t}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
\t\t{proj_cfg_list_id} /* Build configuration list for PBXProject "OllamaCompanion" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{proj_debug_id} /* Debug */,
\t\t\t\t{proj_release_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{core_cfg_list_id} /* Build configuration list for PBXNativeTarget "OllamaCompanionCore" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{core_debug_id} /* Debug */,
\t\t\t\t{core_release_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{app_cfg_list_id} /* Build configuration list for PBXNativeTarget "OllamaCompanion" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{app_debug_id} /* Debug */,
\t\t\t\t{app_release_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
/* End XCConfigurationList section */
\t}};
\trootObject = {project_obj_id} /* Project object */;
}}
"""

    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{core_target_id}"
               BuildableName = "libOllamaCompanionCore.a"
               BlueprintName = "OllamaCompanionCore"
               ReferencedContainer = "container:OllamaCompanion.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target_id}"
               BuildableName = "OllamaCompanion.app"
               BlueprintName = "OllamaCompanion"
               ReferencedContainer = "container:OllamaCompanion.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "OllamaCompanion.app"
            BlueprintName = "OllamaCompanion"
            ReferencedContainer = "container:OllamaCompanion.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
</Scheme>
"""

    (proj_dir / "project.pbxproj").write_text(pbxproj, encoding="utf-8")
    (scheme_dir / "OllamaCompanion.xcscheme").write_text(scheme_xml, encoding="utf-8")
    print(f"    OllamaCompanion.xcodeproj erfolgreich erzeugt ({len(core_files)} Core- & {len(ios_files)} iOS-Quelldateien verknüpft).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
