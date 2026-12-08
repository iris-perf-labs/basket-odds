#!/bin/sh
# Runs the IRIS %UnitTest suite inside the running container and prints one line per test.
#   sh scripts/unit-tests.sh
docker exec -i basket-odds iris session iris -U SC <<'END'
set ^UnitTestRoot = "/tmp/"
do ##class(%UnitTest.Manager).DebugRunTestCase("", "BasketOdds.Tests.Checks", "/noload/nodelete")
set id = $order(^UnitTest.Result(""), -1), pass = 0, fail = 0
set suite = "" for { set suite = $order(^UnitTest.Result(id, suite)) quit:suite=""  set case = "" for { set case = $order(^UnitTest.Result(id, suite, case)) quit:case=""  set m = "" for { set m = $order(^UnitTest.Result(id, suite, case, m)) quit:m=""  set ok = $list(^UnitTest.Result(id, suite, case, m), 1)  set:ok pass = pass + 1  set:'ok fail = fail + 1  write $select(ok: "ok    ", 1: "FAIL  "), m, ! } } }
write $select(fail: "UNIT TESTS: " _ fail _ " FAILED", pass = 0: "UNIT TESTS: NONE RAN", 1: "UNIT TESTS: OK"), " (", pass, " passed)", !
halt
END
