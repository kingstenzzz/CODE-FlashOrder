The deployment structure, app modules and run wrappers are adapted from
HeenaNagda/Order-Fairness, Rashnu subproject commit
05b832c184ea2abe82f9cc794d9753df0e35bf2b (Apache-2.0; see UPSTREAM-LICENSE).
MiniRun files are copied from the user-provided local Order-Fairness-min
artifact and correspond to Determinant/minirun commit
95027e69963c5cf469d0bb650ffbd38b02e8908b. They are ordinary files, not a
Git submodule. The upstream MiniRun checkout contained no license file;
verify redistribution rights before publishing those files.

Changes: parameterized paths and binary names, fresh remote source directories,
node-scaling configuration, current-Ansible path compatibility, propagated
errors, and reset limited to the run's recorded process rather than killall.
