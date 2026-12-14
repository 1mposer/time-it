// Rating route: POST /api/v1/rating (ADR-0005) — validates the body before any
// provider call, then getWeather → evaluateAll → the wire shape (ADR-0004:
// internal localDay/localHour tags stripped, index prepended).

const express = require('express');
const { getWeather: defaultGetWeather } = require('../weather');
const { evaluateAll } = require('../decision/evaluateAll');
const { validateRatingRequest } = require('./validateRatingRequest');
const { sendRouteError, sendValidationError } = require('./errorEnvelope');

function createRatingRouter({ getWeather = defaultGetWeather } = {}) {
  const router = express.Router();

  router.post('/rating', async (req, res) => {
    const body = req.body || {};

    const errors = validateRatingRequest(body);
    if (errors.length > 0) return sendValidationError(res, errors);

    const { lat, lon, activities } = body;

    try {
      // A refused or failed provider call may be answered with the cell's
      // last good forecast; provider misses count against the caller's address.
      const { forecastStart, timezone, hours } = await getWeather(lat, lon, { allowStale: true, clientKey: req.ip });
      const resultActivities = evaluateAll(hours, activities);
      const indexedHours = hours.map(({ localDay, localHour, ...h }, i) => ({ index: i, ...h }));
      res.json({ forecastStart, timezone, activities: resultActivities, hours: indexedHours });
    } catch (err) {
      sendRouteError(res, err);
    }
  });

  return router;
}

module.exports = createRatingRouter;
