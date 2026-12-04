The application stack in the `production` namespace is unhealthy: a Redis database (StatefulSet `redis`) and an application (Deployment `app`) that depends on it.

> **Interview Guidelines:**
> * **Screen Sharing:** Please share your **entire screen** (not just a single browser tab or window) throughout the session.
> * **Timer:** Your elapsed time (`ELAPSED MMm:SSs`) is shown live in the bar at the top of each terminal tab and starts when you click **Start**.

### Your Tasks:
1. Investigate the `production` namespace and find everything that is wrong.
2. Get the `redis` StatefulSet running.
3. Get both `app` replicas running and Ready, using the storage they were meant to use.
4. Make sure `app` can reach Redis through the `redis` Service.

Fix the causes rather than replacing components. When you believe everything is working, click **Check** below to validate your fix.

> If the lab gets into a state you cannot recover from, run `lab-reset` to restore the original starting point (the timer keeps running).
> Stuck? If hints are enabled for your interview, run `hint` for a nudge on the first problem still open (up to 3 per problem). Your interviewer can see how many hints you use.
