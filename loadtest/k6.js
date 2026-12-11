// k6 load test for the Sports tournaments API, run from a temporary VM inside the VPC
// (scripts/loadtest.sh). Steady-traffic variant: ramp up, hold, ramp down, so that the HPA
// (50 % CPU) and then the node ASG scale OUT under load and back IN afterwards.
import http from "k6/http";
import { check, sleep } from "k6";

const BASE = __ENV.BASE_URL;
const PEAK = parseInt(__ENV.PEAK_VUS || "120");

export const options = {
  insecureSkipTLSVerify: true, // the ALB certificate is self-signed in the lab (ADR 0004)
  stages: [
    { duration: "2m", target: Math.round(PEAK / 4) }, // warm-up
    { duration: "3m", target: PEAK }, // ramp to peak
    { duration: "6m", target: PEAK }, // hold: HPA and ASG scale out
    { duration: "1m", target: 0 }, // stop; scale-in is observed afterwards
  ],
  thresholds: {
    http_req_failed: ["rate<0.01"], // < 1 % errors
    http_req_duration: ["p(95)<1500"], // p95 under 1.5 s
  },
};

export default function () {
  const r = Math.random();
  let res;
  if (r < 0.8) {
    res = http.get(`${BASE}/api/items?limit=50`);
  } else if (r < 0.95) {
    res = http.get(`${BASE}/`);
  } else {
    res = http.post(
      `${BASE}/api/items`,
      JSON.stringify({ title: `k6 match ${__VU}-${__ITER}`, description: "load test" }),
      { headers: { "Content-Type": "application/json" } },
    );
  }
  check(res, { "status is 2xx": (x) => x.status >= 200 && x.status < 300 });
  sleep(0.2 + Math.random() * 0.3);
}
