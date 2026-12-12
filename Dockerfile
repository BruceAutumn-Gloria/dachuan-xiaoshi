FROM node:24-bookworm-slim AS build
WORKDIR /app
ADD dachuan-public-source.tar.gz /tmp/build/
RUN cp -R /tmp/build/source/. /app/
RUN npm ci --omit=dev --ignore-scripts
RUN node build.mjs

FROM node:24-bookworm-slim
WORKDIR /app
ENV NODE_ENV=production PORT=3000 BIND_HOST=0.0.0.0 DATA_DIR=/var/lib/dachuan
RUN mkdir -p /var/lib/dachuan && chown node:node /var/lib/dachuan
COPY --from=build /app/package.json /app/package-lock.json ./
COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/dist/server/index.js ./dist/server/index.js
COPY --from=build /app/drizzle ./drizzle
COPY --from=build /app/runtime ./runtime
USER node
EXPOSE 3000
CMD ["node", "runtime/server.mjs"]
