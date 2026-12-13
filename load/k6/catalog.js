// Load test of the catalog API on a CI stand (never production).
// k6 run -e BASE_URL=http://127.0.0.1:8080 load/k6/catalog.js
// Goal (ADR 0005): p95 < 150 ms, < 1 % errors. The mix is close to how people browse a yarn shop:
// home, lists with filters, product cards with big palettes, search by name and by color number.
import http from 'k6/http';
import { check } from 'k6';

const BASE = __ENV.BASE_URL || 'http://127.0.0.1:8080';
const PRODUCTS = Number(__ENV.PRODUCTS || 290); // full synthetic catalog: p-0001 .. p-0290
const PEAK = Number(__ENV.PEAK || 200); // requests per second at the end of the test

export const options = {
  scenarios: {
    browse: {
      executor: 'ramping-arrival-rate',
      startRate: 20,
      timeUnit: '1s',
      preAllocatedVUs: 50,
      maxVUs: Math.max(200, PEAK),
      stages: [
        { target: Math.ceil(PEAK / 2), duration: __ENV.RAMP || '20s' },
        { target: PEAK, duration: __ENV.HOLD || '40s' },
      ],
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    http_req_duration: ['p(95)<150'],
    'http_req_duration{kind:card}': ['p(95)<150'],
    'http_req_duration{kind:list}': ['p(95)<150'],
    'http_req_duration{kind:search}': ['p(95)<150'],
  },
  summaryTrendStats: ['avg', 'p(50)', 'p(95)', 'p(99)', 'max'],
};

const SEARCHES = ['northwind', 'мерино', 'облако 12', '07', 'ghz;f', 'Northwnd', 'спицы', 'шафрановый', 'альпака'];
const FILTERS = [
  'section=pryazha',
  'section=pryazha&filter[brand]=northwind',
  'section=pryazha&sort=price_per_100g_asc',
  'inStock=true&sort=new',
  'section=pryazha&filter[thickness]=fingering,dk&inStock=true',
];

const pick = (xs) => xs[Math.floor(Math.random() * xs.length)];
const productId = () => 'p-' + String(1 + Math.floor(Math.random() * PRODUCTS)).padStart(4, '0');
const params = (kind) => ({ tags: { kind }, headers: { 'Accept-Encoding': 'gzip' } });

export default function () {
  const r = Math.random();
  let res;
  if (r < 0.1) {
    res = http.get(`${BASE}/v1/home`, params('home'));
  } else if (r < 0.4) {
    res = http.get(`${BASE}/v1/catalog/products?${pick(FILTERS)}&limit=24`, params('list'));
  } else if (r < 0.8) {
    res = http.get(`${BASE}/v1/catalog/products/${productId()}`, params('card'));
  } else if (r < 0.95) {
    res = http.get(`${BASE}/v1/search?q=${encodeURIComponent(pick(SEARCHES))}&limit=24`, params('search'));
  } else {
    res = http.get(`${BASE}/v1/search/suggest?q=${encodeURIComponent(pick(SEARCHES).slice(0, 3))}`, params('suggest'));
  }
  check(res, { 'status 200': (x) => x.status === 200 });
}
