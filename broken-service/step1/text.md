The `checkout-api` deployment in the `production` namespace is unhealthy.

> **Interview Guidelines:**
> * **Screen Sharing:** Please share your **entire screen** (not just a single browser tab or window) throughout the session.
> * **Timer:** Your elapsed time (`ELAPSED MMm:SSs`) is shown live in the bar at the top of each terminal tab and starts when you click **Start**.

### Your Tasks:
1. Investigate why the pods in `production` are not running or ready.
2. Fix the configuration issues so that **2 replicas** of `checkout-api` are `Running` and `Ready`.
3. Ensure the `checkout-service` ClusterIP service routes traffic to the pods properly.

When you believe everything is working, click **Check** below to validate your fix.

> If the lab gets into a state you cannot recover from, run `lab-reset` to restore the original starting point (the timer keeps running).
> Stuck? If hints are enabled for your interview, run `hint` for a nudge on the first problem still open (up to 3 per problem). Your interviewer can see how many hints you use.
