final: prev:

let
  rosPkgs = final.rosPackages.jazzy;

  rawDepsMap = builtins.fromJSON (builtins.readFile ./deps.json);
  depsMap = builtins.removeAttrs rawDepsMap [ "_comment" ];

  systemDeps = {
    "eigen" = prev.eigen;
    "libboost-dev" = prev.boost;
    "libopencv-dev" = prev.opencv;
    "yaml-cpp" = prev.yaml-cpp;
    "moreutils" = prev.moreutils;
    "tmux" = prev.tmux;
    "tmuxinator" = prev.tmuxinator;
    "libncurses" = prev.ncurses;
    "libncurses-dev" = prev.ncurses;
    "libpcl-all-dev" = prev.pcl;
    "nlohmann-json-dev" = prev.nlohmann_json;
    "apr" = prev.apr;
    "git" = prev.git;
    "curl" = prev.curl;
    "libjsoncpp-dev" = prev.jsoncpp;
    "libjsoncpp" = prev.jsoncpp;
    "libtins-dev" = prev.libtins;
    "net-tools" = prev.net-tools;
    "nmap" = prev.nmap;
    "spdlog" = prev.spdlog;
    "vtk" = prev.vtk;
    "qtbase5-dev" = prev.qt5.qtbase;
  };

  resolveDep = name:
    let
      nixName = builtins.replaceStrings ["_"] ["-"] name;
    in
    if builtins.hasAttr name systemDeps then systemDeps.${name}
    else if builtins.hasAttr name depsMap then final.mrsCustomPkgs.${name}
    else if builtins.hasAttr nixName rosPkgs then rosPkgs.${nixName}
    else if builtins.hasAttr name rosPkgs then rosPkgs.${name}
    else builtins.trace "⚠️ WARNING: Dependency '${name}' not found!"
    null;

  mrsPackages = prev.lib.mapAttrs (pkgName: pkgData:
    let
      fetchedRepo = builtins.fetchGit {
        url = pkgData.git_remote;
        rev = pkgData.git_rev;
        # submodules = true;
      };
      srcPath = if (pkgData.path or "") == "" then fetchedRepo else fetchedRepo + "/${pkgData.path}";
      resolvedExecDepends = builtins.filter (x: x != null) (builtins.map resolveDep (pkgData.exec_depends or []));
    in
    if (pkgData.build_type or "") == "raw_copy" then
      prev.stdenv.mkDerivation {
        pname = pkgName;
        version = pkgData.version;
        src = srcPath;
        dontConfigure = true;
        dontBuild = true;
        dontStrip = true;
        installPhase = let
          mapping = pkgData.install_mapping or { "*" = "."; };
          copyCommands = prev.lib.mapAttrsToList (src: dest:
            if src == "*" && dest == "." then "cp -a * $out/"
            else "mkdir -p \"$out/$(dirname \"${dest}\")\"\ncp -a \"${src}\" \"$out/${dest}\""
          ) mapping;
        in "mkdir -p $out\n${builtins.concatStringsSep "\n" copyCommands}";
        propagatedBuildInputs = resolvedExecDepends;
      }
    else if pkgData.build_type == "cmake" then
        prev.stdenv.mkDerivation {
          pname = pkgName;
          version = pkgData.version;
          src = "${fetchedRepo}/${pkgData.path}";
          nativeBuildInputs = [ prev.cmake prev.pkg-config ];
          buildInputs = map resolveDep pkgData.build_depends;
          cmakeFlags = [ "-DCMAKE_POLICY_VERSION_MINIMUM=3.5" ];
        }
    else
      rosPkgs.buildRosPackage {
        pname = pkgName;
        version = pkgData.version;
        src = srcPath;
        buildType = "ament_cmake";
        __structuredAttrs = true;
        cmakeFlags = [ "-DCMAKE_NINJA_FORCE_RESPONSE_FILE=1" ];
        env.NIX_CFLAGS_COMPILE = "-Wno-error=nonnull -Wno-nonnull -Wno-register -DPyEval_CallObject=PyObject_CallObject";
        env.ROS_DISTRO = "jazzy";
        separateDebugInfo = false;
        dontStrip = true;
        nativeBuildInputs = builtins.filter (x: x != null) (builtins.map resolveDep pkgData.buildtool_depends);
        buildInputs = builtins.filter (x: x != null) (builtins.map resolveDep pkgData.build_depends);
        propagatedBuildInputs = builtins.filter (x: x != null) (builtins.map resolveDep (pkgData.exec_depends ++ (pkgData.build_export_depends or [])));
        passthru.test_depends = builtins.filter (x: x != null) (builtins.map resolveDep pkgData.test_depends);
        doCheck = false;
        postInstall = "mkdir -p $out";
      }
  ) depsMap;

in {

  mrsCustomPkgs = mrsPackages // {

    livox-sdk2 = if builtins.hasAttr "livox-sdk2" mrsPackages then
      mrsPackages."livox-sdk2".overrideAttrs (old: {

        env = (old.env or {}) // {
          NIX_CFLAGS_COMPILE = (old.env.NIX_CFLAGS_COMPILE or "")
            + " -Wno-unknown-warning-option -Wno-deprecated-declarations -Wno-unused-private-field -Wno-delete-non-abstract-non-virtual-dtor -Wno-non-c-typedef-for-linkage -Wno-unused-const-variable -Wno-unused-parameter -Wno-ignored-qualifiers";
        };

        postPatch = (old.postPatch or "") + ''
          echo "Stripping aggressive -Werror flags from Livox CMake files..."
          find . -type f -name "CMakeLists.txt" -exec sed -i 's/-Werror//g' {} +
          find . -type f -name "*.cmake" -exec sed -i 's/-Werror//g' {} +
          
          echo "Injecting warning suppressions directly into CMake..."
          sed -i '1i set(CMAKE_CXX_FLAGS "''${CMAKE_CXX_FLAGS} -Wno-error=deprecated-literal-operator -Wno-error=deprecated-declarations")' CMakeLists.txt
        '';
      }) 
    else {};

    # 2. Fix for livox_ros_driver2 (Nix sandbox + VTK leak)
    livox_ros_driver2 = if builtins.hasAttr "livox_ros_driver2" mrsPackages then 
      mrsPackages."livox_ros_driver2".overrideAttrs (old: {
        buildInputs = (old.buildInputs or []) ++ [ 
          final.mrsCustomPkgs."livox-sdk2"
          prev.vtk 
          prev.qt5.qtbase 
        ];

        # Cleanly merge the C++ flags here as well
        env = (old.env or {}) // {
          NIX_CFLAGS_COMPILE = (old.env.NIX_CFLAGS_COMPILE or "") 
            + " -Wno-unknown-warning-option -Wno-deprecated-declarations -Wno-unused-private-field -Wno-delete-non-abstract-non-virtual-dtor -Wno-non-c-typedef-for-linkage -Wno-unused-const-variable -Wno-unused-parameter -Wno-ignored-qualifiers";
        };

        postPatch = (old.postPatch or "") + ''
          echo "Bypassing pcl_ros VTK::GUISupportQt leak with a dummy target..."
          # Satisfies CMake's target requirement without actually linking Qt GUI libraries
          sed -i '1i add_library(VTK::GUISupportQt INTERFACE IMPORTED)' CMakeLists.txt

          echo "Linking the livox SDK by target name instead of a hardcoded .so path..."
          sed -i 's/liblivox_lidar_sdk_shared\.so/livox_lidar_sdk_shared/g' CMakeLists.txt

          echo "Stripping hardcoded /usr/local/lib path for Nix hermeticity..."
          sed -i 's|/usr/local/lib||g' CMakeLists.txt
        '';
      }) 
    else {};
  };
}
