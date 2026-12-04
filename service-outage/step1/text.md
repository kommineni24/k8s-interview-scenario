Following a recent production release, `checkout-service` in the `production` namespace is unreachable from `frontend-client`.

> **Interview Guidelines:**
> * **Screen Sharing:** Please share your **entire screen** (not just a single browser tab or window) throughout the session.
> * **Timer:** Your elapsed time (`ELAPSED MMm:SSs`) is shown live in the bar at the top of each terminal tab and starts when you click **Start**.

### Your Tasks:
1. Investigate why the `checkout-api` pods in `production` are failing to start, crashing, or failing readiness checks.
2. Ensure **2 replicas** of `checkout-api` are `Running` and `Ready` with healthy resource limits, configuration, and probes.
3. Ensure `checkout-service` has active endpoints and properly routes HTTP traffic on port `80` to the `checkout-api` pods.
4. Verify that `frontend-client` in the `production` namespace can reach `http://checkout-service` and receive an HTTP `200` response.

When you believe everything is working, click **Check** below to validate your fix.

> If the lab gets into a state you cannot recover from, run `lab-reset` to restore the original starting point (the timer keeps running).
> Stuck? If hints are enabled for your interview, run `hint` for a nudge on the first problem still open (up to 3 per problem). Your interviewer can see how many hints you use.
