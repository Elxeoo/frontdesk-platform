// The 14:00 check-in wave at the front desk: traffic builds up, peaks, and falls back to a quiet afternoon.
//
//   k6 run load/checkin-wave.js
//   k6 run -e PEAK_RATE=300 load/checkin-wave.js
//
// k6 resolves names through DNS, which does not map frontdesk.localhost to this machine,
// so requests go to 127.0.0.1 (the k3d load balancer) and Traefik routes on the Host header.
import http from 'k6/http';
import exec from 'k6/execution';
import { check } from 'k6';

const BASE_URL = __ENV.BASE_URL || 'http://127.0.0.1';
const HOST = __ENV.HOST || 'frontdesk.localhost';
const PEAK_RATE = Number(__ENV.PEAK_RATE || 250);

export const options = {
  scenarios: {
    checkin_wave: {
      executor: 'ramping-arrival-rate',
      startRate: 5,
      timeUnit: '1s',
      preAllocatedVUs: 20,
      maxVUs: 200,
      stages: [
        { duration: '2m', target: Math.round(PEAK_RATE / 5) },
        { duration: '2m', target: PEAK_RATE },
        { duration: '4m', target: PEAK_RATE },
        { duration: '2m', target: 5 },
        { duration: '6m', target: 5 },
      ],
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    // Same line as the latency SLI: a request slower than 0.5 s is a bad request.
    http_req_duration: ['p(95)<500'],
    checks: ['rate>0.99'],
  },
};

const params = (name) => ({
  headers: { Host: HOST, 'Content-Type': 'application/json' },
  tags: { name },
});

function isoDate(daysFromToday) {
  const d = new Date();
  d.setUTCDate(d.getUTCDate() + daysFromToday);
  return d.toISOString().slice(0, 10);
}

export function setup() {
  const res = http.get(`${BASE_URL}/api/rooms`, params('GET /api/rooms'));
  if (res.status !== 200) {
    throw new Error(`GET /api/rooms answered ${res.status}; is the cluster up?`);
  }
  const rooms = res.json('items').map((r) => r.number);
  for (let i = rooms.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [rooms[i], rooms[j]] = [rooms[j], rooms[i]];
  }
  // A random year far ahead, so a run that stopped before cancelling its bookings
  // does not leave stays in the dates the next run uses.
  const firstNight = 365 + Math.floor(Math.random() * 20) * 365;
  return { rooms, firstNight };
}

function get(path, name) {
  const res = http.get(`${BASE_URL}${path}`, params(name));
  check(res, { [`${name} 200`]: (r) => r.status === 200 });
}

// Each iteration number owns one room-night, so no two bookings in a run overlap
// and R2 never answers 409; cancelling frees the night for later runs.
function bookAndCancel(data) {
  const slot = exec.scenario.iterationInTest;
  const room = data.rooms[slot % data.rooms.length];
  const night = data.firstNight + Math.floor(slot / data.rooms.length);
  const body = JSON.stringify({
    room_number: room,
    guest_name: `Load Test ${slot}`,
    arrival_date: isoDate(night),
    departure_date: isoDate(night + 1),
    adults: 1 + (slot % 2),
  });
  const created = http.post(`${BASE_URL}/api/reservations`, body, params('POST /api/reservations'));
  if (!check(created, { 'POST /api/reservations 201': (r) => r.status === 201 })) {
    return;
  }
  const id = created.json('id');
  get(`/api/reservations/${id}`, 'GET /api/reservations/{id}');
  const cancelled = http.post(`${BASE_URL}/api/reservations/${id}/cancel`, null,
    params('POST /api/reservations/{id}/cancel'));
  check(cancelled, { 'POST /api/reservations/{id}/cancel 200': (r) => r.status === 200 });
}

export default function (data) {
  const p = Math.random();
  if (p < 0.4) {
    get('/api/front-desk/arrivals', 'GET /api/front-desk/arrivals');
  } else if (p < 0.6) {
    get('/api/rooms', 'GET /api/rooms');
  } else if (p < 0.75) {
    get('/api/front-desk/in-house', 'GET /api/front-desk/in-house');
  } else if (p < 0.85) {
    get('/api/front-desk/departures', 'GET /api/front-desk/departures');
  } else if (p < 0.9) {
    const room = data.rooms[Math.floor(Math.random() * data.rooms.length)];
    get(`/api/rooms/${room}`, 'GET /api/rooms/{number}');
  } else {
    bookAndCancel(data);
  }
}
