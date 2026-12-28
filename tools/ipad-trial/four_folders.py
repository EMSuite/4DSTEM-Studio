"""4DSTEM: App, UI, Support and Resources as own synchronized folders for the Mac target and a new iPad target.  pad2.py <pbxproj>"""
import re, sys

p = sys.argv[1]
s = open(p).read()
FOLDERS = [("App", "11"), ("UI", "12"), ("Support", "13"), ("Resources", "14")]
MAC, PAD = "000000000000000100000000", "800000000000000100000000"
ROOT = "000000000000000000000010 /* FourDSTEMStudio */"


def insert(before, text):
    global s
    assert s.count(before) == 1, before
    s = s.replace(before, text + before)


# 1. The long exception list goes; DiskDetector stays out of the Resources folder because the target copies it as a folder.
s, n = re.subn(r'(?m)^\t\t300000000000000000000001 /\* Exceptions for "FourDSTEMStudio" folder.*?\n\t\t\};\n', "", s, flags=re.S)
assert n == 1
exceptions = ""
for eid, tid, name in (("300000000000000000000001", MAC, "FourDSTEMStudio"), ("800000000000000000000001", PAD, "FourDSTEMStudioPad")):
    exceptions += f"""		{eid} /* Exceptions for "Resources" folder in "{name}" target */ = {{
			isa = PBXFileSystemSynchronizedBuildFileExceptionSet;
			membershipExceptions = (
				"DiskDetector/disk-detector-heatmap-256.json",
				"DiskDetector/disk-detector-heatmap-256.mlpackage",
			);
			target = {tid} /* {name} */;
		}};
"""
insert("/* End PBXFileSystemSynchronizedBuildFileExceptionSet section */", exceptions)

# 2. The one synchronized folder becomes four, inside an ordinary group on the same path.
s, n = re.subn(r"\t\t000000000000000000000010 /\* FourDSTEMStudio \*/ = \{\n\t\t\tisa = PBXFileSystemSynchronizedRootGroup;.*?\n\t\t\};\n", "", s, flags=re.S)
assert n == 1
groups = ""
for name, tail in FOLDERS:
    exc = ""
    if name == "Resources":
        exc = """			exceptions = (
				300000000000000000000001 /* Exceptions for "Resources" folder in "FourDSTEMStudio" target */,
				800000000000000000000001 /* Exceptions for "Resources" folder in "FourDSTEMStudioPad" target */,
			);
"""
    groups += f"""		0000000000000000000000{tail} /* {name} */ = {{
			isa = PBXFileSystemSynchronizedRootGroup;
{exc}			path = {name};
			sourceTree = "<group>";
		}};
"""
insert("/* End PBXFileSystemSynchronizedRootGroup section */", groups)
LOOSE = [("0000000000000000000000A1", "PrivacyInfo.xcprivacy", "text.xml"), ("0000000000000000000000A2", "mac4DSTEM.icon", "folder.iconcomposer.icon"),
         ("0000000000000000000000A3", "Info.plist", "text.plist.xml"), ("0000000000000000000000A4", "Info-Direct.plist", "text.plist.xml"),
         ("0000000000000000000000A5", "FourDSTEMStudio.entitlements", "text.plist.entitlements"),
         ("0000000000000000000000A6", "FourDSTEMStudio-Direct.entitlements", "text.plist.entitlements")]
insert("/* End PBXFileReference section */", "".join(
    f'\t\t{i} /* {n} */ = {{isa = PBXFileReference; lastKnownFileType = {t}; path = "{n}"; sourceTree = "<group>"; }};\n' for i, n, t in LOOSE)
    + f'\t\t800000000000000000000120 /* FourDSTEMStudioPad.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = FourDSTEMStudioPad.app; sourceTree = BUILT_PRODUCTS_DIR; }};\n')
children = "".join(f"\t\t\t\t0000000000000000000000{t} /* {n} */,\n" for n, t in FOLDERS) + "".join(f"\t\t\t\t{i} /* {n} */,\n" for i, n, _ in LOOSE)
insert("/* End PBXGroup section */", f"""		{ROOT} = {{
			isa = PBXGroup;
			children = (
{children}			);
			path = FourDSTEMStudio;
			sourceTree = "<group>";
		}};
""")
sync = "".join(f"\t\t\t\t0000000000000000000000{t} /* {n} */,\n" for n, t in FOLDERS)
old = f"\t\t\tfileSystemSynchronizedGroups = (\n\t\t\t\t{ROOT},\n"
assert s.count(old) == 1
s = s.replace(old, "\t\t\tfileSystemSynchronizedGroups = (\n" + sync)

# 3. What the one folder gave the Mac target by itself is now named: the privacy manifest and the icon.
build = "".join(f"\t\t{b} /* {n} in Resources */ = {{isa = PBXBuildFile; fileRef = {r} /* {n} */; }};\n" for b, r, n in [
    ("0000000000000000000000B1", LOOSE[0][0], LOOSE[0][1]), ("0000000000000000000000B2", LOOSE[1][0], LOOSE[1][1]),
    ("8000000000000000000000B1", LOOSE[0][0], LOOSE[0][1]), ("8000000000000000000000B2", LOOSE[1][0], LOOSE[1][1]),
    ("8000000000000000000000B3", "F6A1D0DE0001000000000001", "DiskDetector")])
mac_res = "\t\t000000000000000140000000 /* Resources */ = {\n\t\t\tisa = PBXResourcesBuildPhase;\n\t\t\tfiles = (\n"
assert s.count(mac_res) == 1
s = s.replace(mac_res, mac_res + "\t\t\t\t0000000000000000000000B1 /* PrivacyInfo.xcprivacy in Resources */,\n\t\t\t\t0000000000000000000000B2 /* mac4DSTEM.icon in Resources */,\n")

# 4. The iPad target: the same four folders and module name, the packages without Sparkle, no extensions, no XPC helper.
deps = re.findall(r"\t\t\t\t([0-9A-F]{24}) /\* (\w+) \*/,\n", s[s.index("packageProductDependencies = ("):].split(");", 1)[0])
deps = [(i, n) for i, n in deps if n not in ("Sparkle", "DSTEMQuickLook")]
build += "".join(f"\t\t8000000000000000000001{k:02X} /* {n} in Frameworks (Pad) */ = {{isa = PBXBuildFile; productRef = {i} /* {n} */; }};\n" for k, (i, n) in enumerate(deps))
insert("/* End PBXBuildFile section */", build)
insert("/* End PBXNativeTarget section */", f"""		{PAD} /* FourDSTEMStudioPad */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = 800000000000000110000000 /* Build configuration list for PBXNativeTarget "FourDSTEMStudioPad" */;
			buildPhases = (
				800000000000000120000000 /* Sources */,
				800000000000000130000000 /* Frameworks */,
				800000000000000140000000 /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			fileSystemSynchronizedGroups = (
{sync}			);
			name = FourDSTEMStudioPad;
			packageProductDependencies = (
{"".join(f"				{i} /* {n} */,{chr(10)}" for i, n in deps)}			);
			productName = FourDSTEMStudioPad;
			productReference = 800000000000000000000120 /* FourDSTEMStudioPad.app */;
			productType = "com.apple.product-type.application";
		}};
""")
insert("/* End PBXFrameworksBuildPhase section */", """		800000000000000130000000 /* Frameworks */ = {
			isa = PBXFrameworksBuildPhase;
			files = (
%s			);
		};
""" % "".join(f"\t\t\t\t8000000000000000000001{k:02X} /* {n} in Frameworks (Pad) */,\n" for k, (_, n) in enumerate(deps)))
insert("/* End PBXResourcesBuildPhase section */", """		800000000000000140000000 /* Resources */ = {
			isa = PBXResourcesBuildPhase;
			files = (
				8000000000000000000000B1 /* PrivacyInfo.xcprivacy in Resources */,
				8000000000000000000000B2 /* mac4DSTEM.icon in Resources */,
				8000000000000000000000B3 /* DiskDetector in Resources */,
			);
		};
""")
insert("/* End PBXSourcesBuildPhase section */", """		800000000000000120000000 /* Sources */ = {
			isa = PBXSourcesBuildPhase;
			files = (
			);
		};
""")
last = "\t\t\t\t700000000000000100000000 /* HDF5Helper */,\n\t\t\t);\n\t\t};\n/* End PBXProject"
assert s.count(last) == 1
s = s.replace(last, last.replace("\t\t\t);", f"\t\t\t\t{PAD} /* FourDSTEMStudioPad */,\n\t\t\t);", 1))
prod = "\t\t\t\t700000000000000000000120 /* HDF5Helper.xpc */,\n"
assert s.count(prod) == 1
s = s.replace(prod, prod + "\t\t\t\t800000000000000000000120 /* FourDSTEMStudioPad.app */,\n")

configs, listed = "", ""
for k, name in enumerate(("Debug", "Develop", "Release")):
    cid = f"80000000000000011{k + 1}000000"
    listed += f'\t\t\t\t{cid} /* {name} configuration for PBXNativeTarget "FourDSTEMStudioPad" */,\n'
    configs += f"""		{cid} /* {name} configuration for PBXNativeTarget "FourDSTEMStudioPad" */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ASSETCATALOG_COMPILER_APPICON_NAME = mac4DSTEM;
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = 1;
				GENERATE_INFOPLIST_FILE = YES;
				INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES;
				INFOPLIST_KEY_UILaunchScreen_Generation = YES;
				INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
				IPHONEOS_DEPLOYMENT_TARGET = 26.0;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = com.mac4dstem.experiment.pad;
				PRODUCT_MODULE_NAME = FourDSTEMStudio;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SDKROOT = iphoneos;
				SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
				SWIFT_APPROACHABLE_CONCURRENCY = YES;
				SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor;
				SWIFT_EMIT_LOC_STRINGS = YES;
				SWIFT_OPTIMIZATION_LEVEL = "{'-Onone' if name == 'Debug' else '-O'}";
				SWIFT_PACKAGE_NAME = "$(SRCROOT:file:lower:c99extidentifier)";
				SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES;
				SWIFT_VERSION = 5.0;
				TARGETED_DEVICE_FAMILY = 2;
			}};
			name = {name};
		}};
"""
insert("/* End XCBuildConfiguration section */", configs)
insert("/* End XCConfigurationList section */", f"""		800000000000000110000000 /* Build configuration list for PBXNativeTarget "FourDSTEMStudioPad" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
{listed}			);
			defaultConfigurationName = Release;
		}};
""")
open(p, "w").write(s)
print("ok,", len(deps), "packages linked in the iPad target")
