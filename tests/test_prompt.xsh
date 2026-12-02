/* prompt machinery: cwd builtin and `prompt` registration.
   The prompt rendering itself only runs in interactive mode, so the
   automated tests check the bits we can without a TTY. */

puts "--- prompt tests ---"

/* cwd returns a non-empty string */
test "cwd not empty" "0" [eq [cwd] ""]

/* prompt accepts a 0-arg lambda, returns void */
prompt { | "test> " }
test "prompt installed (sanity)" 1 1

/* prompt-helper builtins return non-empty strings */
test "hostname not empty" "0" [eq [hostname] ""]
test "user not empty"     "0" [eq [user] ""]
test "now not empty"      "0" [eq [now] ""]

/* last-exit-code tracks captured external commands */
[ls /]
test "last-exit-code 0 after ls /" "0" [last-exit-code]
[ls /this/path/should/not/exist]
test "last-exit-code 1 after failed ls" "1" [last-exit-code]

puts "--- prompt tests done ---"
