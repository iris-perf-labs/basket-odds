# Install with IPM

Docker is the main way to run Basket Odds (see the README). This page is the second way:
install the package with IPM into the SC namespace of an SCO instance you already run.

## 1. IPM in %SYS

On the SCO Community image IPM does not install in SC or USER (sco-bug-reports issue 33).
Install it in %SYS and map it into SC:

```objectscript
zn "%SYS"
set r=##class(%Net.HttpRequest).%New(),r.Server="pm.community.intersystems.com",r.SSLConfiguration="ISC.FeatureTracker.SSL.Config"
do r.Get("/packages/zpm/latest/installer"),$system.OBJ.LoadStream(r.HttpResponse.Data,"c")
zpm "enable -map -ns SC"
```

## 2. Load the package in SC

Copy the repository to a folder the instance can read, then:

```objectscript
zn "SC"
zpm "load /path/to/basket-odds -v"
```

The install downloads the contest dataset at a pinned commit, checks each file against
`data/SHA256SUMS`, loads it, and runs the same steps and checks as the Docker build.
It needs internet once, for the dataset. It takes 3 to 10 minutes, depending on the CPUs the instance has, most of it the
simulation of 500 futures.

Your instance keeps its own passwords. The roles BasketOddsViewer and BasketOddsApprover
are created; the demo users sam and viewer only when `BO_DEMO_PASSWORD` is set in the
environment of the instance. Without it, sign in with your own account.

In SCO's production the install adds its own items, one workflow role and the workflow user `sam`
(the planner who answers the issue analyses), and sets the interval of SCO's issue analysis queue
to 5 seconds. Set it back in the production settings if your instance needs the original value.

## 3. Check

The install prints one line per check and ends with:

```
CHECK: OK
[SC|basket-odds]	Activate SUCCESS
```

Then the API answers:

```sh
curl -u <user>:<password> http://localhost:52773/api/basketodds/v1/status
```

`"ready":true` means the odds and the data health check are in place.
