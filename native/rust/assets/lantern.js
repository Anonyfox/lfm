// Lantern, the page-load simulator of Lighthouse and Chrome DevTools, from @paulirish/trace_engine
// 0.0.70 (models/trace/lantern), bundled with esbuild as one script exposing the global Lantern.
// Its licence is lantern-LICENSE.txt (BSD-3-Clause). Unmodified; regenerate with
// native/rust/assets/lantern-bundle.sh.
"use strict";
var Lantern = (() => {
  var __defProp = Object.defineProperty;
  var __getOwnPropDesc = Object.getOwnPropertyDescriptor;
  var __getOwnPropNames = Object.getOwnPropertyNames;
  var __hasOwnProp = Object.prototype.hasOwnProperty;
  var __export = (target, all) => {
    for (var name in all)
      __defProp(target, name, { get: all[name], enumerable: true });
  };
  var __copyProps = (to, from, except, desc) => {
    if (from && typeof from === "object" || typeof from === "function") {
      for (let key of __getOwnPropNames(from))
        if (!__hasOwnProp.call(to, key) && key !== except)
          __defProp(to, key, { get: () => from[key], enumerable: !(desc = __getOwnPropDesc(from, key)) || desc.enumerable });
    }
    return to;
  };
  var __toCommonJS = (mod) => __copyProps(__defProp({}, "__esModule", { value: true }), mod);

  // ../te/package/models/trace/lantern/lantern.js
  var lantern_exports = {};
  __export(lantern_exports, {
    Core: () => core_exports,
    Graph: () => graph_exports,
    Metrics: () => metrics_exports,
    Simulation: () => simulation_exports,
    Types: () => types_exports
  });

  // ../te/package/models/trace/lantern/core/core.js
  var core_exports = {};
  __export(core_exports, {
    LanternError: () => LanternError,
    NetworkAnalyzer: () => NetworkAnalyzer
  });

  // ../te/package/models/trace/lantern/core/LanternError.js
  var LanternError = class extends Error {
  };

  // ../te/package/models/trace/lantern/core/NetworkAnalyzer.js
  var UrlUtils = class {
    /**
     * Determine if url1 equals url2, ignoring URL fragments.
     */
    static equalWithExcludedFragments(url1, url2) {
      try {
        const urla = new URL(url1);
        urla.hash = "";
        const urlb = new URL(url2);
        urlb.hash = "";
        return urla.href === urlb.href;
      } catch {
        return false;
      }
    }
  };
  var INITIAL_CWD = 14 * 1024;
  var DEFAULT_SERVER_RESPONSE_PERCENTAGE = 0.4;
  var SERVER_RESPONSE_PERCENTAGE_OF_TTFB = {
    Document: 0.9,
    XHR: 0.9,
    Fetch: 0.9
  };
  var NetworkAnalyzer = class _NetworkAnalyzer {
    static get summary() {
      return "__SUMMARY__";
    }
    static groupByOrigin(records) {
      const grouped = /* @__PURE__ */ new Map();
      records.forEach((item) => {
        const key = item.parsedURL.securityOrigin;
        if (key.startsWith("chrome-extension:")) {
          return;
        }
        const group = grouped.get(key) || [];
        group.push(item);
        grouped.set(key, group);
      });
      return grouped;
    }
    static getSummary(values) {
      values.sort((a, b) => a - b);
      let median;
      if (values.length === 0) {
        median = values[0];
      } else if (values.length % 2 === 0) {
        const a = values[Math.floor((values.length - 1) / 2)];
        const b = values[Math.floor((values.length - 1) / 2) + 1];
        median = (a + b) / 2;
      } else {
        median = values[Math.floor((values.length - 1) / 2)];
      }
      return {
        min: values[0],
        max: values[values.length - 1],
        avg: values.reduce((a, b) => a + b, 0) / values.length,
        median
      };
    }
    static summarize(values) {
      const summaryByKey = /* @__PURE__ */ new Map();
      const allEstimates = [];
      for (const [key, estimates] of values) {
        summaryByKey.set(key, _NetworkAnalyzer.getSummary(estimates));
        allEstimates.push(...estimates);
      }
      summaryByKey.set(_NetworkAnalyzer.summary, _NetworkAnalyzer.getSummary(allEstimates));
      return summaryByKey;
    }
    static estimateValueByOrigin(requests, iteratee) {
      const connectionWasReused = _NetworkAnalyzer.estimateIfConnectionWasReused(requests);
      const groupedByOrigin = _NetworkAnalyzer.groupByOrigin(requests);
      const estimates = /* @__PURE__ */ new Map();
      for (const [origin, originRequests] of groupedByOrigin.entries()) {
        let originEstimates = [];
        for (const request of originRequests) {
          const timing = request.timing;
          if (!timing) {
            continue;
          }
          const value = iteratee({
            request,
            timing,
            connectionReused: connectionWasReused.get(request.requestId)
          });
          if (typeof value !== "undefined") {
            originEstimates = originEstimates.concat(value);
          }
        }
        if (!originEstimates.length) {
          continue;
        }
        estimates.set(origin, originEstimates);
      }
      return estimates;
    }
    /**
     * Estimates the observed RTT to each origin based on how long the connection setup.
     * For h1 and h2, this could includes two estimates - one for the TCP handshake, another for
     * SSL negotiation.
     * For h3, we get only one estimate since QUIC establishes a secure connection in a
     * single handshake.
     * This is the most accurate and preferred method of measurement when the data is available.
     */
    static estimateRTTViaConnectionTiming(info) {
      const { timing, connectionReused, request } = info;
      if (connectionReused) {
        return;
      }
      const { connectStart, sslStart, sslEnd, connectEnd } = timing;
      if (connectEnd >= 0 && connectStart >= 0 && request.protocol.startsWith("h3")) {
        return connectEnd - connectStart;
      }
      if (sslStart >= 0 && sslEnd >= 0 && sslStart !== connectStart) {
        return [connectEnd - sslStart, sslStart - connectStart];
      }
      if (connectStart >= 0 && connectEnd >= 0) {
        return connectEnd - connectStart;
      }
      return;
    }
    /**
     * Estimates the observed RTT to each origin based on how long a download took on a fresh connection.
     * NOTE: this will tend to overestimate the actual RTT quite significantly as the download can be
     * slow for other reasons as well such as bandwidth constraints.
     */
    static estimateRTTViaDownloadTiming(info) {
      const { timing, connectionReused, request } = info;
      if (connectionReused) {
        return;
      }
      if (request.transferSize <= INITIAL_CWD) {
        return;
      }
      if (!Number.isFinite(timing.receiveHeadersEnd) || timing.receiveHeadersEnd < 0) {
        return;
      }
      const totalTime = request.networkEndTime - request.networkRequestTime;
      const downloadTimeAfterFirstByte = totalTime - timing.receiveHeadersEnd;
      const numberOfRoundTrips = Math.log2(request.transferSize / INITIAL_CWD);
      if (numberOfRoundTrips > 5) {
        return;
      }
      return downloadTimeAfterFirstByte / numberOfRoundTrips;
    }
    /**
     * Estimates the observed RTT to each origin based on how long it took until Chrome could
     * start sending the actual request when a new connection was required.
     * NOTE: this will tend to overestimate the actual RTT as the request can be delayed for other
     * reasons as well such as more SSL handshakes if TLS False Start is not enabled.
     */
    static estimateRTTViaSendStartTiming(info) {
      const { timing, connectionReused, request } = info;
      if (connectionReused) {
        return;
      }
      if (!Number.isFinite(timing.sendStart) || timing.sendStart < 0) {
        return;
      }
      let roundTrips = 1;
      if (!request.protocol.startsWith("h3")) {
        roundTrips += 1;
      }
      if (request.parsedURL.scheme === "https") {
        roundTrips += 1;
      }
      return timing.sendStart / roundTrips;
    }
    /**
     * Estimates the observed RTT to each origin based on how long it took until Chrome received the
     * headers of the response (~TTFB).
     * NOTE: this is the most inaccurate way to estimate the RTT, but in some environments it's all
     * we have access to :(
     */
    static estimateRTTViaHeadersEndTiming(info) {
      const { timing, connectionReused, request } = info;
      if (!Number.isFinite(timing.receiveHeadersEnd) || timing.receiveHeadersEnd < 0) {
        return;
      }
      if (!request.resourceType) {
        return;
      }
      const serverResponseTimePercentage = SERVER_RESPONSE_PERCENTAGE_OF_TTFB[request.resourceType] || DEFAULT_SERVER_RESPONSE_PERCENTAGE;
      const estimatedServerResponseTime = timing.receiveHeadersEnd * serverResponseTimePercentage;
      let roundTrips = 1;
      if (!connectionReused) {
        roundTrips += 1;
        if (!request.protocol.startsWith("h3")) {
          roundTrips += 1;
        }
        if (request.parsedURL.scheme === "https") {
          roundTrips += 1;
        }
      }
      return Math.max((timing.receiveHeadersEnd - estimatedServerResponseTime) / roundTrips, 3);
    }
    /**
     * Given the RTT to each origin, estimates the observed server response times.
     */
    static estimateResponseTimeByOrigin(records, rttByOrigin) {
      return _NetworkAnalyzer.estimateValueByOrigin(records, ({ request, timing }) => {
        if (request.serverResponseTime !== void 0) {
          return request.serverResponseTime;
        }
        if (!Number.isFinite(timing.receiveHeadersEnd) || timing.receiveHeadersEnd < 0) {
          return;
        }
        if (!Number.isFinite(timing.sendEnd) || timing.sendEnd < 0) {
          return;
        }
        const ttfb = timing.receiveHeadersEnd - timing.sendEnd;
        const origin = request.parsedURL.securityOrigin;
        const rtt = rttByOrigin.get(origin) || rttByOrigin.get(_NetworkAnalyzer.summary) || 0;
        return Math.max(ttfb - rtt, 0);
      });
    }
    static canTrustConnectionInformation(requests) {
      const connectionIdWasStarted = /* @__PURE__ */ new Map();
      for (const request of requests) {
        const started = connectionIdWasStarted.get(request.connectionId) || !request.connectionReused;
        connectionIdWasStarted.set(request.connectionId, started);
      }
      if (connectionIdWasStarted.size <= 1) {
        return false;
      }
      return Array.from(connectionIdWasStarted.values()).every((started) => started);
    }
    static isMultiplexedProtocol(protocol) {
      return protocol === "h2" || Boolean(protocol?.startsWith("h3"));
    }
    /**
     * Returns a map of requestId -> connectionReused, estimating the information if the information
     * available in the records themselves appears untrustworthy.
     */
    static estimateIfConnectionWasReused(records, options) {
      const { forceCoarseEstimates = false } = options || {};
      if (!forceCoarseEstimates && _NetworkAnalyzer.canTrustConnectionInformation(records)) {
        return new Map(records.map((request) => [request.requestId, Boolean(request.connectionReused)]));
      }
      const connectionWasReused = /* @__PURE__ */ new Map();
      const groupedByOrigin = _NetworkAnalyzer.groupByOrigin(records);
      for (const originRecords of groupedByOrigin.values()) {
        const earliestReusePossible = originRecords.map((request) => request.networkEndTime).reduce((a, b) => Math.min(a, b), Infinity);
        for (const request of originRecords) {
          connectionWasReused.set(request.requestId, request.networkRequestTime >= earliestReusePossible || _NetworkAnalyzer.isMultiplexedProtocol(request.protocol));
        }
        const firstRecord = originRecords.reduce((a, b) => {
          return a.networkRequestTime > b.networkRequestTime ? b : a;
        });
        connectionWasReused.set(firstRecord.requestId, false);
      }
      return connectionWasReused;
    }
    /**
     * Estimates the RTT to each origin by examining observed network timing information.
     * Attempts to use the most accurate information first and falls back to coarser estimates when it
     * is unavailable.
     */
    static estimateRTTByOrigin(records, options) {
      const {
        forceCoarseEstimates = false,
        // coarse estimates include lots of extra time and noise
        // multiply by some factor to deflate the estimates a bit.
        coarseEstimateMultiplier = 0.3,
        useDownloadEstimates = true,
        useSendStartEstimates = true,
        useHeadersEndEstimates = true
      } = options || {};
      const connectionWasReused = _NetworkAnalyzer.estimateIfConnectionWasReused(records);
      const groupedByOrigin = _NetworkAnalyzer.groupByOrigin(records);
      const estimatesByOrigin = /* @__PURE__ */ new Map();
      for (const [origin, originRequests] of groupedByOrigin.entries()) {
        let collectEstimates2 = function(estimator, multiplier = 1) {
          for (const request of originRequests) {
            const timing = request.timing;
            if (!timing || !request.transferSize) {
              continue;
            }
            const estimates = estimator({
              request,
              timing,
              connectionReused: connectionWasReused.get(request.requestId)
            });
            if (estimates === void 0) {
              continue;
            }
            if (!Array.isArray(estimates)) {
              originEstimates.push(estimates * multiplier);
            } else {
              originEstimates.push(...estimates.map((e) => e * multiplier));
            }
          }
        };
        var collectEstimates = collectEstimates2;
        const originEstimates = [];
        if (!forceCoarseEstimates) {
          collectEstimates2(this.estimateRTTViaConnectionTiming);
        }
        if (!originEstimates.length) {
          if (useDownloadEstimates) {
            collectEstimates2(this.estimateRTTViaDownloadTiming, coarseEstimateMultiplier);
          }
          if (useSendStartEstimates) {
            collectEstimates2(this.estimateRTTViaSendStartTiming, coarseEstimateMultiplier);
          }
          if (useHeadersEndEstimates) {
            collectEstimates2(this.estimateRTTViaHeadersEndTiming, coarseEstimateMultiplier);
          }
        }
        if (originEstimates.length) {
          estimatesByOrigin.set(origin, originEstimates);
        }
      }
      return _NetworkAnalyzer.summarize(estimatesByOrigin);
    }
    static estimateMinimumRTTByOrigin(records, options) {
      const rttByOrigin = /* @__PURE__ */ new Map();
      for (const [origin, summary] of _NetworkAnalyzer.estimateRTTByOrigin(records, options).entries()) {
        rttByOrigin.set(origin, summary.min);
      }
      return rttByOrigin;
    }
    /**
     * Estimates the server response time of each origin. RTT times must be passed in.
     */
    static estimateServerResponseTimeByOrigin(records, options) {
      const estimatesByOrigin = _NetworkAnalyzer.estimateResponseTimeByOrigin(records, options.rttByOrigin);
      return _NetworkAnalyzer.summarize(estimatesByOrigin);
    }
    /**
     * Computes the average throughput for the given requests in bits/second.
     * Excludes data URI, failed or otherwise incomplete, and cached requests.
     * Returns null if there were no analyzable network requests.
     */
    static estimateThroughput(records) {
      let totalBytes = 0;
      const timeBoundaries = records.reduce((boundaries, request) => {
        const scheme = request.parsedURL?.scheme;
        if (scheme === "data" || request.fromDiskCache || request.fromMemoryCache || request.failed || !request.finished || request.statusCode > 300 || !request.transferSize) {
          return boundaries;
        }
        totalBytes += request.transferSize;
        boundaries.push({ time: request.responseHeadersEndTime / 1e3, isStart: true });
        boundaries.push({ time: request.networkEndTime / 1e3, isStart: false });
        return boundaries;
      }, []).sort((a, b) => a.time - b.time);
      if (!timeBoundaries.length) {
        return null;
      }
      let inflight = 0;
      let currentStart = 0;
      let totalDuration = 0;
      timeBoundaries.forEach((boundary) => {
        if (boundary.isStart) {
          if (inflight === 0) {
            currentStart = boundary.time;
          }
          inflight++;
        } else {
          inflight--;
          if (inflight === 0) {
            totalDuration += boundary.time - currentStart;
          }
        }
      });
      if (!totalDuration) {
        return null;
      }
      return totalBytes * 8 / totalDuration;
    }
    static computeRTTAndServerResponseTime(records) {
      const rttByOrigin = _NetworkAnalyzer.estimateMinimumRTTByOrigin(records);
      const minimumRtt = rttByOrigin.size ? Math.min(...Array.from(rttByOrigin.values())) : 0;
      const responseTimeSummaries = _NetworkAnalyzer.estimateServerResponseTimeByOrigin(records, {
        rttByOrigin
      });
      const additionalRttByOrigin = /* @__PURE__ */ new Map();
      const serverResponseTimeByOrigin = /* @__PURE__ */ new Map();
      for (const [origin, summary] of responseTimeSummaries.entries()) {
        const rttForOrigin = rttByOrigin.get(origin) || minimumRtt;
        additionalRttByOrigin.set(origin, rttForOrigin - minimumRtt);
        serverResponseTimeByOrigin.set(origin, summary.median);
      }
      for (const [origin, rttForOrigin] of rttByOrigin.entries()) {
        if (!additionalRttByOrigin.has(origin)) {
          additionalRttByOrigin.set(origin, rttForOrigin - minimumRtt);
        }
      }
      return {
        rtt: minimumRtt,
        additionalRttByOrigin,
        serverResponseTimeByOrigin
      };
    }
    static analyze(records) {
      const throughput = _NetworkAnalyzer.estimateThroughput(records);
      if (throughput === null) {
        return null;
      }
      return {
        throughput,
        ..._NetworkAnalyzer.computeRTTAndServerResponseTime(records)
      };
    }
    static findResourceForUrl(records, resourceUrl) {
      const exactMatch = records.find((request) => resourceUrl.startsWith(request.url) && UrlUtils.equalWithExcludedFragments(request.url, resourceUrl));
      if (exactMatch) {
        return exactMatch;
      }
      const origin = URL.parse(resourceUrl)?.origin;
      if (!origin) {
        return void 0;
      }
      return records.find((request) => {
        if (!request.redirectDestination || request.url !== `${origin}/`) {
          return false;
        }
        const finalRequest = _NetworkAnalyzer.resolveRedirects(request);
        return finalRequest.resourceType === "Document" && !finalRequest.failed && URL.parse(finalRequest.url)?.origin !== origin;
      });
    }
    static findLastDocumentForUrl(records, resourceUrl) {
      const matchingRequests = records.filter((request) => request.resourceType === "Document" && !request.failed && // Note: `request.url` should never have a fragment, else this optimization gives wrong results.
      resourceUrl.startsWith(request.url) && UrlUtils.equalWithExcludedFragments(request.url, resourceUrl));
      return matchingRequests[matchingRequests.length - 1];
    }
    /**
     * Resolves redirect chain given a main document.
     * See: {@link NetworkAnalyzer.findLastDocumentForUrl} for how to retrieve main document.
     */
    static resolveRedirects(request) {
      while (request.redirectDestination) {
        request = request.redirectDestination;
      }
      return request;
    }
  };

  // ../te/package/models/trace/lantern/graph/graph.js
  var graph_exports = {};
  __export(graph_exports, {
    BaseNode: () => BaseNode,
    CPUNode: () => CPUNode,
    NetworkNode: () => NetworkNode,
    PageDependencyGraph: () => PageDependencyGraph
  });

  // ../te/package/models/trace/lantern/graph/BaseNode.js
  var BaseNode = class _BaseNode {
    static types = {
      NETWORK: "network",
      CPU: "cpu"
    };
    _id;
    _isMainDocument;
    dependents;
    dependencies;
    constructor(id) {
      this._id = id;
      this._isMainDocument = false;
      this.dependents = [];
      this.dependencies = [];
    }
    get id() {
      return this._id;
    }
    get type() {
      throw new LanternError("Unimplemented");
    }
    /**
     * In microseconds
     */
    get startTime() {
      throw new LanternError("Unimplemented");
    }
    /**
     * In microseconds
     */
    get endTime() {
      throw new LanternError("Unimplemented");
    }
    setIsMainDocument(value) {
      this._isMainDocument = value;
    }
    isMainDocument() {
      return this._isMainDocument;
    }
    getDependents() {
      return this.dependents.slice();
    }
    getNumberOfDependents() {
      return this.dependents.length;
    }
    getDependencies() {
      return this.dependencies.slice();
    }
    getNumberOfDependencies() {
      return this.dependencies.length;
    }
    getRootNode() {
      let rootNode = this;
      while (rootNode.dependencies.length) {
        rootNode = rootNode.dependencies[0];
      }
      return rootNode;
    }
    addDependent(node) {
      node.addDependency(this);
    }
    addDependency(node) {
      if (node === this) {
        throw new LanternError("Cannot add dependency on itself");
      }
      if (this.dependencies.includes(node)) {
        return;
      }
      node.dependents.push(this);
      this.dependencies.push(node);
    }
    removeDependent(node) {
      node.removeDependency(this);
    }
    removeDependency(node) {
      if (!this.dependencies.includes(node)) {
        return;
      }
      const thisIndex = node.dependents.indexOf(this);
      node.dependents.splice(thisIndex, 1);
      this.dependencies.splice(this.dependencies.indexOf(node), 1);
    }
    // Unused in devtools, but used in LH.
    removeAllDependencies() {
      for (const node of this.dependencies.slice()) {
        this.removeDependency(node);
      }
    }
    /**
     * Computes whether the given node is anywhere in the dependency graph of this node.
     * While this method can prevent cycles, it walks the graph and should be used sparingly.
     * Nodes are always considered dependent on themselves for the purposes of cycle detection.
     */
    isDependentOn(node) {
      let isDependentOnNode = false;
      this.traverse((currentNode) => {
        if (isDependentOnNode) {
          return;
        }
        isDependentOnNode = currentNode === node;
      }, (currentNode) => {
        if (isDependentOnNode) {
          return [];
        }
        return currentNode.getDependencies();
      });
      return isDependentOnNode;
    }
    /**
     * Clones the node's information without adding any dependencies/dependents.
     */
    cloneWithoutRelationships() {
      const node = new _BaseNode(this.id);
      node.setIsMainDocument(this._isMainDocument);
      return node;
    }
    /**
     * Clones the entire graph connected to this node filtered by the optional predicate. If a node is
     * included by the predicate, all nodes along the paths between the node and the root will be included. If the
     * node this was called on is not included in the resulting filtered graph, the method will throw.
     *
     * This does not clone NetworkNode's `record` or `rawRecord` fields. It may be reasonable to clone the former,
     * to assist in graph construction, but the latter should never be cloned as one constraint of Lantern is that
     * the underlying data records are accessible for plain object reference equality checks.
     */
    cloneWithRelationships(predicate) {
      const rootNode = this.getRootNode();
      const idsToIncludedClones = /* @__PURE__ */ new Map();
      rootNode.traverse((node) => {
        if (idsToIncludedClones.has(node.id)) {
          return;
        }
        if (predicate === void 0) {
          idsToIncludedClones.set(node.id, node.cloneWithoutRelationships());
          return;
        }
        if (predicate(node)) {
          node.traverse(
            (node2) => idsToIncludedClones.set(node2.id, node2.cloneWithoutRelationships()),
            // Dependencies already cloned have already cloned ancestors, so no need to visit again.
            (node2) => node2.dependencies.filter((parent) => !idsToIncludedClones.has(parent.id))
          );
        }
      });
      rootNode.traverse((originalNode) => {
        const clonedNode = idsToIncludedClones.get(originalNode.id);
        if (!clonedNode) {
          return;
        }
        for (const dependency of originalNode.dependencies) {
          const clonedDependency = idsToIncludedClones.get(dependency.id);
          if (!clonedDependency) {
            throw new LanternError("Dependency somehow not cloned");
          }
          clonedNode.addDependency(clonedDependency);
        }
      });
      const clonedThisNode = idsToIncludedClones.get(this.id);
      if (!clonedThisNode) {
        throw new LanternError("Cloned graph missing node");
      }
      return clonedThisNode;
    }
    /**
     * Traverses all connected nodes in BFS order, calling `callback` exactly once
     * on each. `traversalPath` is the shortest (though not necessarily unique)
     * path from `node` to the root of the iteration.
     *
     * The `getNextNodes` function takes a visited node and returns which nodes to
     * visit next. It defaults to returning the node's dependents.
     */
    traverse(callback, getNextNodes) {
      for (const { node, traversalPath } of this.traverseGenerator(getNextNodes)) {
        callback(node, traversalPath);
      }
    }
    /**
     * @see BaseNode.traverse
     */
    // clang-format off
    *traverseGenerator(getNextNodes) {
      if (!getNextNodes) {
        getNextNodes = (node) => node.getDependents();
      }
      const queue = [[this]];
      const visited = /* @__PURE__ */ new Set([this.id]);
      while (queue.length) {
        const traversalPath = queue.shift();
        const node = traversalPath[0];
        yield { node, traversalPath };
        for (const nextNode of getNextNodes(node)) {
          if (visited.has(nextNode.id)) {
            continue;
          }
          visited.add(nextNode.id);
          queue.push([nextNode, ...traversalPath]);
        }
      }
    }
    /**
     * If the given node has a cycle, returns a path representing that cycle.
     * Else returns null.
     *
     * Does a DFS on in its dependent graph.
     */
    static findCycle(node, direction = "both") {
      if (direction === "both") {
        return _BaseNode.findCycle(node, "dependents") || _BaseNode.findCycle(node, "dependencies");
      }
      const visited = /* @__PURE__ */ new Set();
      const currentPath = [];
      const toVisit = [node];
      const depthAdded = /* @__PURE__ */ new Map([[node, 0]]);
      while (toVisit.length) {
        const currentNode = toVisit.pop();
        if (currentPath.includes(currentNode)) {
          return currentPath;
        }
        if (visited.has(currentNode)) {
          continue;
        }
        while (currentPath.length > depthAdded.get(currentNode)) {
          currentPath.pop();
        }
        visited.add(currentNode);
        currentPath.push(currentNode);
        const nodesToExplore = direction === "dependents" ? currentNode.dependents : currentNode.dependencies;
        for (const nextNode of nodesToExplore) {
          if (toVisit.includes(nextNode)) {
            continue;
          }
          toVisit.push(nextNode);
          depthAdded.set(nextNode, currentPath.length);
        }
      }
      return null;
    }
    canDependOn(node) {
      return node.startTime <= this.startTime;
    }
  };

  // ../te/package/models/trace/lantern/graph/CPUNode.js
  var CPUNode = class _CPUNode extends BaseNode {
    _event;
    _childEvents;
    correctedEndTs;
    // TODO(crbug.com/568836981): Remove once v8.evaluateModule includes `url` in
    // all supported Chrome versions.
    #scriptUrlById;
    constructor(parentEvent, childEvents = [], correctedEndTs, scriptUrlById) {
      const nodeId = `${parentEvent.tid}.${parentEvent.ts}`;
      super(nodeId);
      this._event = parentEvent;
      this._childEvents = childEvents;
      this.correctedEndTs = correctedEndTs;
      this.#scriptUrlById = scriptUrlById;
    }
    get type() {
      return BaseNode.types.CPU;
    }
    get startTime() {
      return this._event.ts;
    }
    get endTime() {
      if (this.correctedEndTs) {
        return this.correctedEndTs;
      }
      return this._event.ts + this._event.dur;
    }
    get duration() {
      return this.endTime - this.startTime;
    }
    get event() {
      return this._event;
    }
    get childEvents() {
      return this._childEvents;
    }
    // TODO(crbug.com/568836981): Remove once v8.evaluateModule includes `url` in
    // all supported Chrome versions.
    getScriptUrlById(scriptId) {
      return this.#scriptUrlById?.get(scriptId);
    }
    /**
     * Returns true if this node contains a Layout task.
     */
    didPerformLayout() {
      return this._childEvents.some((evt) => evt.name === "Layout");
    }
    /**
     * Returns the script URLs that had their EvaluateScript or v8.evaluateModule events occur in this task.
     */
    getEvaluateScriptURLs() {
      const urls = /* @__PURE__ */ new Set();
      for (const event of this._childEvents) {
        if (event.name === "EvaluateScript" || event.name === "v8.evaluateModule") {
          if (event.args.data?.url) {
            urls.add(event.args.data.url);
          }
          continue;
        }
        if (event.name === "ModuleEvaluated" && event.args.data?.scriptId !== void 0) {
          const url = this.#scriptUrlById?.get(event.args.data.scriptId);
          if (url) {
            urls.add(url);
          }
        }
      }
      return urls;
    }
    cloneWithoutRelationships() {
      return new _CPUNode(this._event, this._childEvents, this.correctedEndTs, this.#scriptUrlById);
    }
  };

  // ../te/package/models/trace/lantern/graph/NetworkNode.js
  var NON_NETWORK_SCHEMES = [
    "blob",
    // @see https://developer.mozilla.org/en-US/docs/Web/API/URL/createObjectURL
    "data",
    // @see https://developer.mozilla.org/en-US/docs/Web/HTTP/Basics_of_HTTP/Data_URIs
    "intent",
    // @see https://developer.chrome.com/docs/multidevice/android/intents/
    "file",
    // @see https://en.wikipedia.org/wiki/File_URI_scheme
    "filesystem",
    // @see https://developer.mozilla.org/en-US/docs/Web/API/FileSystem
    "chrome-extension"
  ];
  function isNonNetworkProtocol(protocol) {
    const urlScheme = protocol.includes(":") ? protocol.slice(0, protocol.indexOf(":")) : protocol;
    return NON_NETWORK_SCHEMES.includes(urlScheme);
  }
  var NetworkNode = class _NetworkNode extends BaseNode {
    _request;
    constructor(networkRequest) {
      super(networkRequest.requestId);
      this._request = networkRequest;
    }
    get type() {
      return BaseNode.types.NETWORK;
    }
    get startTime() {
      return this._request.rendererStartTime * 1e3;
    }
    get endTime() {
      return this._request.networkEndTime * 1e3;
    }
    get rawRequest() {
      return this._request.rawRequest;
    }
    get request() {
      return this._request;
    }
    get initiatorType() {
      return this._request.initiator.type;
    }
    get fromDiskCache() {
      return Boolean(this._request.fromDiskCache);
    }
    get isNonNetworkProtocol() {
      return isNonNetworkProtocol(this.request.protocol) || // But `protocol` can fail to be populated if the request fails, so fallback to scheme.
      isNonNetworkProtocol(this.request.parsedURL.scheme);
    }
    /**
     * Returns whether this network request can be downloaded without a TCP connection.
     * During simulation we treat data coming in over a network connection separately from on-device data.
     */
    get isConnectionless() {
      return this.fromDiskCache || this.isNonNetworkProtocol;
    }
    hasRenderBlockingPriority() {
      const renderBlocking = this._request.renderBlocking;
      if (renderBlocking === "non_blocking" || renderBlocking === "dynamically_injected_non_blocking" || renderBlocking === "potentially_blocking") {
        return false;
      }
      if (renderBlocking === "blocking") {
        return true;
      }
      const priority = this._request.priority;
      const isScript = this._request.resourceType === "Script";
      const isDocument = this._request.resourceType === "Document";
      const isBlockingScript = priority === "High" && isScript;
      const isBlockingHtmlImport = priority === "High" && isDocument;
      return priority === "VeryHigh" || isBlockingScript || isBlockingHtmlImport;
    }
    cloneWithoutRelationships() {
      const node = new _NetworkNode(this._request);
      node.setIsMainDocument(this._isMainDocument);
      return node;
    }
  };

  // ../te/package/models/trace/lantern/graph/PageDependencyGraph.js
  var SCHEDULABLE_TASK_TITLE_LH = "RunTask";
  var SCHEDULABLE_TASK_TITLE_ALT1 = "ThreadControllerImpl::RunTask";
  var SCHEDULABLE_TASK_TITLE_ALT2 = "ThreadControllerImpl::DoWork";
  var SCHEDULABLE_TASK_TITLE_ALT3 = "TaskQueueManager::ProcessTaskFromWorkQueue";
  var SIGNIFICANT_DUR_THRESHOLD_MS = 10;
  var IGNORED_MIME_TYPES_REGEX = /^video/;
  var PageDependencyGraph = class _PageDependencyGraph {
    static getNetworkInitiators(request) {
      if (!request.initiator) {
        return [];
      }
      if (request.initiator.url) {
        return [request.initiator.url];
      }
      if (request.initiator.type === "script") {
        const scriptURLs = /* @__PURE__ */ new Set();
        let stack = request.initiator.stack;
        while (stack) {
          const callFrames = stack.callFrames || [];
          for (const frame of callFrames) {
            if (frame.url) {
              scriptURLs.add(frame.url);
            }
          }
          stack = stack.parent;
        }
        return Array.from(scriptURLs);
      }
      return [];
    }
    static getNetworkNodeOutput(networkRequests) {
      const nodes = [];
      const idToNodeMap = /* @__PURE__ */ new Map();
      const urlToNodeMap = /* @__PURE__ */ new Map();
      const frameIdToNodeMap = /* @__PURE__ */ new Map();
      networkRequests.forEach((request) => {
        if (IGNORED_MIME_TYPES_REGEX.test(request.mimeType)) {
          return;
        }
        if (request.fromWorker) {
          return;
        }
        while (idToNodeMap.has(request.requestId)) {
          request.requestId += ":duplicate";
        }
        const node = new NetworkNode(request);
        nodes.push(node);
        const urlList = urlToNodeMap.get(request.url) || [];
        urlList.push(node);
        idToNodeMap.set(request.requestId, node);
        urlToNodeMap.set(request.url, urlList);
        if (request.frameId && request.resourceType === "Document" && request.documentURL === request.url) {
          const value = frameIdToNodeMap.has(request.frameId) ? null : node;
          frameIdToNodeMap.set(request.frameId, value);
        }
      });
      return { nodes, idToNodeMap, urlToNodeMap, frameIdToNodeMap };
    }
    static isScheduleableTask(evt) {
      return evt.name === SCHEDULABLE_TASK_TITLE_LH || evt.name === SCHEDULABLE_TASK_TITLE_ALT1 || evt.name === SCHEDULABLE_TASK_TITLE_ALT2 || evt.name === SCHEDULABLE_TASK_TITLE_ALT3;
    }
    /**
     * There should *always* be at least one top level event, having 0 typically means something is
     * drastically wrong with the trace and we should just give up early and loudly.
     */
    static assertHasToplevelEvents(events) {
      const hasToplevelTask = events.some(this.isScheduleableTask);
      if (!hasToplevelTask) {
        throw new LanternError("Could not find any top level events");
      }
    }
    static getCPUNodes(mainThreadEvents) {
      const nodes = [];
      let i = 0;
      _PageDependencyGraph.assertHasToplevelEvents(mainThreadEvents);
      const scriptUrlById = /* @__PURE__ */ new Map();
      while (i < mainThreadEvents.length) {
        const evt = mainThreadEvents[i];
        i++;
        if (!_PageDependencyGraph.isScheduleableTask(evt) || !evt.dur) {
          continue;
        }
        let correctedEndTs = void 0;
        const children = [];
        for (const endTime = evt.ts + evt.dur; i < mainThreadEvents.length && mainThreadEvents[i].ts < endTime; i++) {
          const event = mainThreadEvents[i];
          if (_PageDependencyGraph.isScheduleableTask(event) && event.dur) {
            correctedEndTs = Math.max(event.ts - 1, evt.ts);
            break;
          }
          if (event.name === "v8.compileModule" && event.args.data?.scriptId !== void 0 && event.args.data.url) {
            scriptUrlById.set(event.args.data.scriptId, event.args.data.url);
          }
          children.push(event);
        }
        nodes.push(new CPUNode(evt, children, correctedEndTs, scriptUrlById));
      }
      return nodes;
    }
    static linkNetworkNodes(rootNode, networkNodeOutput) {
      networkNodeOutput.nodes.forEach((node) => {
        const directInitiatorRequest = node.request.initiatorRequest || rootNode.request;
        const directInitiatorNode = networkNodeOutput.idToNodeMap.get(directInitiatorRequest.requestId) || rootNode;
        const canDependOnInitiator = !directInitiatorNode.isDependentOn(node) && node.canDependOn(directInitiatorNode);
        const initiators = _PageDependencyGraph.getNetworkInitiators(node.request);
        if (initiators.length) {
          initiators.forEach((initiator) => {
            const parentCandidates = networkNodeOutput.urlToNodeMap.get(initiator) || [];
            if (parentCandidates.length === 1 && parentCandidates[0].startTime <= node.startTime && !parentCandidates[0].isDependentOn(node)) {
              node.addDependency(parentCandidates[0]);
            } else if (canDependOnInitiator) {
              directInitiatorNode.addDependent(node);
            }
          });
        } else if (canDependOnInitiator) {
          directInitiatorNode.addDependent(node);
        }
        if (node !== rootNode && node.getDependencies().length === 0 && node.canDependOn(rootNode)) {
          node.addDependency(rootNode);
        }
        if (!node.request.redirects) {
          return;
        }
        const redirects = [...node.request.redirects, node.request];
        for (let i = 1; i < redirects.length; i++) {
          const redirectNode = networkNodeOutput.idToNodeMap.get(redirects[i - 1].requestId);
          const actualNode = networkNodeOutput.idToNodeMap.get(redirects[i].requestId);
          if (actualNode && redirectNode) {
            actualNode.addDependency(redirectNode);
          }
        }
      });
    }
    static linkCPUNodes(rootNode, networkNodeOutput, cpuNodes) {
      const linkableResourceTypes = /* @__PURE__ */ new Set([
        "XHR",
        "Fetch",
        "Script"
      ]);
      function addDependentNetworkRequest(cpuNode, reqId) {
        const networkNode = networkNodeOutput.idToNodeMap.get(reqId);
        if (!networkNode || // Ignore all network nodes that started before this CPU task started
        // A network request that started earlier could not possibly have been started by this task
        networkNode.startTime <= cpuNode.startTime) {
          return;
        }
        const { request } = networkNode;
        const resourceType = request.resourceType || request.redirectDestination?.resourceType;
        if (!linkableResourceTypes.has(resourceType)) {
          return;
        }
        cpuNode.addDependent(networkNode);
      }
      function addDependencyOnFrame(cpuNode, frameId) {
        if (!frameId) {
          return;
        }
        const networkNode = networkNodeOutput.frameIdToNodeMap.get(frameId);
        if (!networkNode) {
          return;
        }
        if (networkNode.startTime >= cpuNode.startTime) {
          return;
        }
        cpuNode.addDependency(networkNode);
      }
      function addDependencyOnUrl(cpuNode, url) {
        if (!url) {
          return;
        }
        const minimumAllowableTimeSinceNetworkNodeEnd = -100 * 1e3;
        const candidates = networkNodeOutput.urlToNodeMap.get(url) || [];
        let minCandidate = null;
        let minDistance = Infinity;
        for (const candidate of candidates) {
          if (cpuNode.startTime <= candidate.startTime) {
            continue;
          }
          const distance = cpuNode.startTime - candidate.endTime;
          if (distance >= minimumAllowableTimeSinceNetworkNodeEnd && distance < minDistance) {
            minCandidate = candidate;
            minDistance = distance;
          }
        }
        if (!minCandidate) {
          return;
        }
        cpuNode.addDependency(minCandidate);
      }
      const timers = /* @__PURE__ */ new Map();
      for (const node of cpuNodes) {
        for (const evt of node.childEvents) {
          if (!evt.args.data) {
            continue;
          }
          const argsUrl = evt.args.data.url;
          const stackTraceUrls = (evt.args.data.stackTrace || []).map((l) => l.url).filter(Boolean);
          switch (evt.name) {
            case "TimerInstall":
              timers.set(evt.args.data.timerId, node);
              stackTraceUrls.forEach((url) => addDependencyOnUrl(node, url));
              break;
            case "TimerFire": {
              const installer = timers.get(evt.args.data.timerId);
              if (!installer || installer.endTime > node.startTime) {
                break;
              }
              installer.addDependent(node);
              break;
            }
            case "InvalidateLayout":
            case "ScheduleStyleRecalculation":
              addDependencyOnFrame(node, evt.args.data.frame);
              stackTraceUrls.forEach((url) => addDependencyOnUrl(node, url));
              break;
            case "EvaluateScript":
            case "v8.evaluateModule":
              addDependencyOnFrame(node, evt.args.data.frame);
              addDependencyOnUrl(node, argsUrl);
              stackTraceUrls.forEach((url) => addDependencyOnUrl(node, url));
              break;
            // TODO(crbug.com/568836981): Remove this workaround once v8.evaluateModule
            // includes `args.data.url` in all supported Chrome versions.
            case "ModuleEvaluated": {
              addDependencyOnFrame(node, evt.args.data.frame);
              if (evt.args.data.scriptId !== void 0) {
                const moduleUrl = node.getScriptUrlById(evt.args.data.scriptId);
                if (moduleUrl) {
                  addDependencyOnUrl(node, moduleUrl);
                }
              }
              break;
            }
            case "XHRReadyStateChange":
              if (evt.args.data.readyState !== 4) {
                break;
              }
              addDependencyOnUrl(node, argsUrl);
              stackTraceUrls.forEach((url) => addDependencyOnUrl(node, url));
              break;
            case "FunctionCall":
            case "v8.compile":
            case "v8.compileModule":
              addDependencyOnFrame(node, evt.args.data.frame);
              addDependencyOnUrl(node, argsUrl);
              break;
            case "ParseAuthorStyleSheet":
              addDependencyOnFrame(node, evt.args.data.frame);
              addDependencyOnUrl(node, evt.args.data.styleSheetUrl);
              break;
            case "ResourceSendRequest":
              addDependencyOnFrame(node, evt.args.data.frame);
              addDependentNetworkRequest(node, evt.args.data.requestId);
              stackTraceUrls.forEach((url) => addDependencyOnUrl(node, url));
              break;
          }
        }
        if (node.getNumberOfDependencies() === 0 && node.canDependOn(rootNode)) {
          node.addDependency(rootNode);
        }
      }
      const minimumEvtDur = SIGNIFICANT_DUR_THRESHOLD_MS * 1e3;
      let foundFirstLayout = false;
      let foundFirstPaint = false;
      let foundFirstParse = false;
      for (const node of cpuNodes) {
        let isFirst = false;
        if (!foundFirstLayout && node.childEvents.some((evt) => evt.name === "Layout")) {
          isFirst = foundFirstLayout = true;
        }
        if (!foundFirstPaint && node.childEvents.some((evt) => evt.name === "Paint")) {
          isFirst = foundFirstPaint = true;
        }
        if (!foundFirstParse && node.childEvents.some((evt) => evt.name === "ParseHTML")) {
          isFirst = foundFirstParse = true;
        }
        if (isFirst || node.duration >= minimumEvtDur) {
          continue;
        }
        if (node.getNumberOfDependencies() === 1 || node.getNumberOfDependents() <= 1) {
          _PageDependencyGraph.pruneNode(node);
        }
      }
    }
    /**
     * Removes the given node from the graph, but retains all paths between its dependencies and
     * dependents.
     */
    static pruneNode(node) {
      const dependencies = node.getDependencies();
      const dependents = node.getDependents();
      for (const dependency of dependencies) {
        node.removeDependency(dependency);
        for (const dependent of dependents) {
          dependency.addDependent(dependent);
        }
      }
      for (const dependent of dependents) {
        node.removeDependent(dependent);
      }
    }
    /**
     * TODO: remove when CDT backend in Lighthouse is gone. Until then, this is a useful debugging tool
     * to find delta between using CDP or the trace to create the network requests.
     *
     * When a test fails using the trace backend, I enabled this debug method and copied the network
     * requests when CDP was used, then when trace is used, and diff'd them. This method helped
     * remove non-logical differences from the comparison (order of properties, slight rounding
     * discrepancies, removing object cycles, etc).
     *
     * When using for a unit test, make sure to do `.only` so you are getting what you expect.
     */
    static debugNormalizeRequests(lanternRequests) {
      for (const request of lanternRequests) {
        request.rendererStartTime = Math.round(request.rendererStartTime * 1e3) / 1e3;
        request.networkRequestTime = Math.round(request.networkRequestTime * 1e3) / 1e3;
        request.responseHeadersEndTime = Math.round(request.responseHeadersEndTime * 1e3) / 1e3;
        request.networkEndTime = Math.round(request.networkEndTime * 1e3) / 1e3;
      }
      for (const r of lanternRequests) {
        delete r.rawRequest;
        if (r.initiatorRequest) {
          r.initiatorRequest = { id: r.initiatorRequest.requestId };
        }
        if (r.redirectDestination) {
          r.redirectDestination = { id: r.redirectDestination.requestId };
        }
        if (r.redirectSource) {
          r.redirectSource = { id: r.redirectSource.requestId };
        }
        if (r.redirects) {
          r.redirects = r.redirects.map((r2) => r2.requestId);
        }
      }
      const requests = lanternRequests.map((r) => ({
        requestId: r.requestId,
        connectionId: r.connectionId,
        connectionReused: r.connectionReused,
        url: r.url,
        protocol: r.protocol,
        parsedURL: r.parsedURL,
        documentURL: r.documentURL,
        rendererStartTime: r.rendererStartTime,
        networkRequestTime: r.networkRequestTime,
        responseHeadersEndTime: r.responseHeadersEndTime,
        networkEndTime: r.networkEndTime,
        transferSize: r.transferSize,
        resourceSize: r.resourceSize,
        fromDiskCache: r.fromDiskCache,
        fromMemoryCache: r.fromMemoryCache,
        finished: r.finished,
        statusCode: r.statusCode,
        redirectSource: r.redirectSource,
        redirectDestination: r.redirectDestination,
        redirects: r.redirects,
        failed: r.failed,
        initiator: r.initiator,
        timing: r.timing ? {
          requestTime: r.timing.requestTime,
          proxyStart: r.timing.proxyStart,
          proxyEnd: r.timing.proxyEnd,
          dnsStart: r.timing.dnsStart,
          dnsEnd: r.timing.dnsEnd,
          connectStart: r.timing.connectStart,
          connectEnd: r.timing.connectEnd,
          sslStart: r.timing.sslStart,
          sslEnd: r.timing.sslEnd,
          workerStart: r.timing.workerStart,
          workerReady: r.timing.workerReady,
          workerFetchStart: r.timing.workerFetchStart,
          workerRespondWithSettled: r.timing.workerRespondWithSettled,
          sendStart: r.timing.sendStart,
          sendEnd: r.timing.sendEnd,
          pushStart: r.timing.pushStart,
          pushEnd: r.timing.pushEnd,
          receiveHeadersStart: r.timing.receiveHeadersStart,
          receiveHeadersEnd: r.timing.receiveHeadersEnd
        } : r.timing,
        resourceType: r.resourceType,
        mimeType: r.mimeType,
        priority: r.priority,
        initiatorRequest: r.initiatorRequest,
        frameId: r.frameId,
        fromWorker: r.fromWorker,
        isLinkPreload: r.isLinkPreload,
        serverResponseTime: r.serverResponseTime
      })).filter((r) => !r.fromWorker);
      const debug = requests;
      console.log(debug);
    }
    static createGraph(mainThreadEvents, networkRequests, url) {
      const networkNodeOutput = _PageDependencyGraph.getNetworkNodeOutput(networkRequests);
      const cpuNodes = _PageDependencyGraph.getCPUNodes(mainThreadEvents);
      const { requestedUrl, mainDocumentUrl } = url;
      if (!requestedUrl) {
        throw new LanternError("requestedUrl is required to get the root request");
      }
      if (!mainDocumentUrl) {
        throw new LanternError("mainDocumentUrl is required to get the main resource");
      }
      const rootRequest = NetworkAnalyzer.findResourceForUrl(networkRequests, requestedUrl);
      if (!rootRequest) {
        throw new LanternError("rootRequest not found");
      }
      const rootNode = networkNodeOutput.idToNodeMap.get(rootRequest.requestId);
      if (!rootNode) {
        throw new LanternError("rootNode not found");
      }
      const mainDocumentRequest = NetworkAnalyzer.findLastDocumentForUrl(networkRequests, mainDocumentUrl);
      if (!mainDocumentRequest) {
        throw new LanternError("mainDocumentRequest not found");
      }
      const mainDocumentNode = networkNodeOutput.idToNodeMap.get(mainDocumentRequest.requestId);
      if (!mainDocumentNode) {
        throw new LanternError("mainDocumentNode not found");
      }
      _PageDependencyGraph.linkNetworkNodes(rootNode, networkNodeOutput);
      _PageDependencyGraph.linkCPUNodes(rootNode, networkNodeOutput, cpuNodes);
      mainDocumentNode.setIsMainDocument(true);
      if (NetworkNode.findCycle(rootNode)) {
        throw new LanternError("Invalid dependency graph created, cycle detected");
      }
      return rootNode;
    }
    // Unused, but useful for debugging.
    static printGraph(rootNode, widthInCharacters = 80) {
      function padRight(str, target, padChar = " ") {
        return str + padChar.repeat(Math.max(target - str.length, 0));
      }
      const nodes = [];
      rootNode.traverse((node) => nodes.push(node));
      nodes.sort((a, b) => a.startTime - b.startTime);
      const nodeToLabel = /* @__PURE__ */ new Map();
      rootNode.traverse((node) => {
        const ascii = 65 + nodeToLabel.size;
        let label;
        if (ascii > 90) {
          label = `Z${ascii - 90}`;
        } else {
          label = String.fromCharCode(ascii);
        }
        nodeToLabel.set(node, label);
      });
      const min = nodes[0].startTime;
      const max = nodes.reduce((max2, node) => Math.max(max2, node.endTime), 0);
      const totalTime = max - min;
      const timePerCharacter = totalTime / widthInCharacters;
      nodes.forEach((node) => {
        const offset = Math.round((node.startTime - min) / timePerCharacter);
        const length = Math.ceil((node.endTime - node.startTime) / timePerCharacter);
        const bar = padRight("", offset) + padRight("", length, "=");
        const displayName = node.request ? node.request.url : node.type;
        console.log(padRight(bar, widthInCharacters), `| ${displayName.slice(0, 50)}`);
      });
      console.log();
      nodes.forEach((node) => {
        const displayName = node.request ? node.request.url : node.type;
        console.log(nodeToLabel.get(node), displayName.slice(0, widthInCharacters - 5));
        for (const child of node.dependents) {
          const displayName2 = child.request ? child.request.url : child.type;
          console.log("  ->", nodeToLabel.get(child), displayName2.slice(0, widthInCharacters - 10));
        }
        console.log();
      });
      const cyclePath = NetworkNode.findCycle(rootNode);
      console.log("Cycle?", cyclePath ? "yes" : "no");
      if (cyclePath) {
        const path = [...cyclePath];
        path.push(path[0]);
        console.log(path.map((node) => nodeToLabel.get(node)).join(" -> "));
      }
    }
  };

  // ../te/package/models/trace/lantern/metrics/metrics.js
  var metrics_exports = {};
  __export(metrics_exports, {
    FirstContentfulPaint: () => FirstContentfulPaint,
    Interactive: () => Interactive,
    LargestContentfulPaint: () => LargestContentfulPaint,
    MaxPotentialFID: () => MaxPotentialFID,
    Metric: () => Metric,
    SpeedIndex: () => SpeedIndex,
    TBTUtils: () => TBTUtils_exports,
    TotalBlockingTime: () => TotalBlockingTime
  });

  // ../te/package/models/trace/lantern/metrics/Metric.js
  var Metric = class {
    static getScriptUrls(dependencyGraph, treatNodeAsRenderBlocking) {
      const scriptUrls = /* @__PURE__ */ new Set();
      dependencyGraph.traverse((node) => {
        if (node.type !== BaseNode.types.NETWORK) {
          return;
        }
        if (node.request.resourceType !== "Script") {
          return;
        }
        if (treatNodeAsRenderBlocking?.(node)) {
          scriptUrls.add(node.request.url);
        }
      });
      return scriptUrls;
    }
    static get coefficients() {
      throw new LanternError("coefficients unimplemented!");
    }
    /**
     * Returns the coefficients, scaled by the throttling settings if needed by the metric.
     * Some lantern metrics (speed-index) use components in their estimate that are not
     * from the simulator. In this case, we need to adjust the coefficients as the target throttling
     * settings change.
     */
    static getScaledCoefficients(_rttMs) {
      return this.coefficients;
    }
    static getOptimisticGraph(_dependencyGraph, _processedNavigation) {
      throw new LanternError("Optimistic graph unimplemented!");
    }
    static getPessimisticGraph(_dependencyGraph, _processedNavigation) {
      throw new LanternError("Pessmistic graph unimplemented!");
    }
    static getEstimateFromSimulation(simulationResult, _extras) {
      return simulationResult;
    }
    static compute(data, extras) {
      const { simulator, graph, processedNavigation } = data;
      const metricName = this.name.replace("Lantern", "");
      const optimisticGraph = this.getOptimisticGraph(graph, processedNavigation);
      const pessimisticGraph = this.getPessimisticGraph(graph, processedNavigation);
      let simulateOptions = { label: `optimistic${metricName}` };
      const optimisticSimulation = simulator.simulate(optimisticGraph, simulateOptions);
      simulateOptions = { label: `pessimistic${metricName}` };
      const pessimisticSimulation = simulator.simulate(pessimisticGraph, simulateOptions);
      const optimisticEstimate = this.getEstimateFromSimulation(optimisticSimulation, { ...extras, optimistic: true });
      const pessimisticEstimate = this.getEstimateFromSimulation(pessimisticSimulation, { ...extras, optimistic: false });
      const coefficients = this.getScaledCoefficients(simulator.rtt);
      const interceptMultiplier = coefficients.intercept > 0 ? Math.min(1, optimisticEstimate.timeInMs / 1e3) : 1;
      const timing = coefficients.intercept * interceptMultiplier + coefficients.optimistic * optimisticEstimate.timeInMs + coefficients.pessimistic * pessimisticEstimate.timeInMs;
      return {
        timing,
        optimisticEstimate,
        pessimisticEstimate,
        optimisticGraph,
        pessimisticGraph
      };
    }
  };

  // ../te/package/models/trace/lantern/metrics/FirstContentfulPaint.js
  function getMainFrameId(dependencyGraph) {
    const root = dependencyGraph.getRootNode();
    return root.type === BaseNode.types.NETWORK ? root.request.frameId : void 0;
  }
  function isMainFrameNode(node, mainFrameId) {
    return !mainFrameId || !node.request.frameId || node.request.frameId === mainFrameId;
  }
  var FirstContentfulPaint = class extends Metric {
    static get coefficients() {
      return {
        intercept: 0,
        optimistic: 0.5,
        pessimistic: 0.5
      };
    }
    /**
     * Computes the set of URLs that *appeared* to be render-blocking based on our filter,
     * *but definitely were not* render-blocking based on the timing of their EvaluateScript task.
     * It also computes the set of corresponding CPU node ids that were needed for the paint at the
     * given timestamp.
     */
    static getRenderBlockingNodeData(graph, { cutoffTimestamp, treatNodeAsRenderBlocking, additionalCpuNodesToTreatAsRenderBlocking }) {
      const scriptUrlToNodeMap = /* @__PURE__ */ new Map();
      const cpuNodes = [];
      graph.traverse((node) => {
        if (node.type === BaseNode.types.CPU) {
          if (node.startTime <= cutoffTimestamp) {
            cpuNodes.push(node);
          }
          const scriptUrls = node.getEvaluateScriptURLs();
          for (const url of scriptUrls) {
            const existing = scriptUrlToNodeMap.get(url) || node;
            scriptUrlToNodeMap.set(url, node.startTime < existing.startTime ? node : existing);
          }
        }
      });
      cpuNodes.sort((a, b) => a.startTime - b.startTime);
      const possiblyRenderBlockingScriptUrls = Metric.getScriptUrls(graph, (node) => {
        return node.endTime <= cutoffTimestamp && treatNodeAsRenderBlocking(node);
      });
      const definitelyNotRenderBlockingScriptUrls = /* @__PURE__ */ new Set();
      const renderBlockingCpuNodeIds = /* @__PURE__ */ new Set();
      for (const url of possiblyRenderBlockingScriptUrls) {
        const cpuNodeForUrl = scriptUrlToNodeMap.get(url);
        if (!cpuNodeForUrl) {
          continue;
        }
        if (cpuNodes.includes(cpuNodeForUrl)) {
          renderBlockingCpuNodeIds.add(cpuNodeForUrl.id);
          continue;
        }
        definitelyNotRenderBlockingScriptUrls.add(url);
      }
      const firstLayout = cpuNodes.find((node) => node.didPerformLayout());
      if (firstLayout) {
        renderBlockingCpuNodeIds.add(firstLayout.id);
      }
      const firstPaint = cpuNodes.find((node) => node.childEvents.some((e) => e.name === "Paint"));
      if (firstPaint) {
        renderBlockingCpuNodeIds.add(firstPaint.id);
      }
      const firstParse = cpuNodes.find((node) => node.childEvents.some((e) => e.name === "ParseHTML"));
      if (firstParse) {
        renderBlockingCpuNodeIds.add(firstParse.id);
      }
      if (additionalCpuNodesToTreatAsRenderBlocking) {
        cpuNodes.filter(additionalCpuNodesToTreatAsRenderBlocking).forEach((node) => renderBlockingCpuNodeIds.add(node.id));
      }
      return {
        definitelyNotRenderBlockingScriptUrls,
        renderBlockingCpuNodeIds
      };
    }
    /**
     * Computes the graph required for the first paint of interest.
     */
    static getFirstPaintBasedGraph(dependencyGraph, { cutoffTimestamp, treatNodeAsRenderBlocking, additionalCpuNodesToTreatAsRenderBlocking }) {
      const rbData = this.getRenderBlockingNodeData(dependencyGraph, {
        cutoffTimestamp,
        treatNodeAsRenderBlocking,
        additionalCpuNodesToTreatAsRenderBlocking
      });
      const { definitelyNotRenderBlockingScriptUrls, renderBlockingCpuNodeIds } = rbData;
      return dependencyGraph.cloneWithRelationships((node) => {
        if (node.type === BaseNode.types.NETWORK) {
          const endedAfterPaint = node.endTime > cutoffTimestamp || node.startTime > cutoffTimestamp;
          if (endedAfterPaint && !node.isMainDocument()) {
            return false;
          }
          const url = node.request.url;
          if (definitelyNotRenderBlockingScriptUrls.has(url)) {
            return false;
          }
          return treatNodeAsRenderBlocking(node);
        }
        return renderBlockingCpuNodeIds.has(node.id);
      });
    }
    static getOptimisticGraph(dependencyGraph, processedNavigation) {
      const mainFrameId = getMainFrameId(dependencyGraph);
      return this.getFirstPaintBasedGraph(dependencyGraph, {
        cutoffTimestamp: processedNavigation.timestamps.firstContentfulPaint,
        // In the optimistic graph we exclude resources that appeared to be render-blocking but were
        // initiated by a script. While they typically have a very high importance and tend to have a
        // significant impact on the page's content, these resources don't technically block rendering.
        // Subframe resources cannot block main-frame FCP.
        treatNodeAsRenderBlocking: (node) => isMainFrameNode(node, mainFrameId) && node.hasRenderBlockingPriority() && node.initiatorType !== "script"
      });
    }
    static getPessimisticGraph(dependencyGraph, processedNavigation) {
      const mainFrameId = getMainFrameId(dependencyGraph);
      return this.getFirstPaintBasedGraph(dependencyGraph, {
        cutoffTimestamp: processedNavigation.timestamps.firstContentfulPaint,
        // Subframe resources cannot block main-frame FCP.
        treatNodeAsRenderBlocking: (node) => isMainFrameNode(node, mainFrameId) && node.hasRenderBlockingPriority()
      });
    }
  };

  // ../te/package/models/trace/lantern/metrics/Interactive.js
  var CRITICAL_LONG_TASK_THRESHOLD = 20;
  var Interactive = class _Interactive extends Metric {
    static get coefficients() {
      return {
        intercept: 0,
        optimistic: 0.45,
        pessimistic: 0.55
      };
    }
    static getOptimisticGraph(dependencyGraph) {
      const minimumCpuTaskDuration = CRITICAL_LONG_TASK_THRESHOLD * 1e3;
      return dependencyGraph.cloneWithRelationships((node) => {
        if (node.type === BaseNode.types.CPU) {
          return node.duration > minimumCpuTaskDuration;
        }
        const isImage = node.request.resourceType === "Image";
        const isScript = node.request.resourceType === "Script";
        return !isImage && (isScript || node.request.priority === "High" || node.request.priority === "VeryHigh");
      });
    }
    static getPessimisticGraph(dependencyGraph) {
      return dependencyGraph;
    }
    static getEstimateFromSimulation(simulationResult, extras) {
      if (!extras.lcpResult) {
        throw new LanternError("missing lcpResult");
      }
      const lastTaskAt = _Interactive.getLastLongTaskEndTime(simulationResult.nodeTimings);
      const minimumTime = extras.optimistic ? extras.lcpResult.optimisticEstimate.timeInMs : extras.lcpResult.pessimisticEstimate.timeInMs;
      return {
        timeInMs: Math.max(minimumTime, lastTaskAt),
        nodeTimings: simulationResult.nodeTimings
      };
    }
    static compute(data, extras) {
      const lcpResult = extras?.lcpResult;
      if (!lcpResult) {
        throw new LanternError("LCP is required to calculate the Interactive metric");
      }
      const metricResult = super.compute(data, extras);
      metricResult.timing = Math.max(metricResult.timing, lcpResult.timing);
      return metricResult;
    }
    static getLastLongTaskEndTime(nodeTimings, duration = 50) {
      return Array.from(nodeTimings.entries()).filter(([node, timing]) => {
        if (node.type !== BaseNode.types.CPU) {
          return false;
        }
        return timing.duration > duration;
      }).map(([_, timing]) => timing.endTime).reduce((max, x) => Math.max(max || 0, x || 0), 0);
    }
  };

  // ../te/package/models/trace/lantern/metrics/LargestContentfulPaint.js
  var SAME_FRAME_TIMESTAMP_TOLERANCE_US = 10;
  function stripUrlHash(urlStr) {
    if (!urlStr.includes("#")) {
      return urlStr;
    }
    try {
      const url = new URL(urlStr);
      url.hash = "";
      return url.href;
    } catch {
      return urlStr;
    }
  }
  var LargestContentfulPaint = class _LargestContentfulPaint extends Metric {
    static get coefficients() {
      return {
        intercept: 0,
        optimistic: 0.5,
        pessimistic: 0.5
      };
    }
    /**
     * Low priority image nodes are usually offscreen and very unlikely to be the
     * resource that is required for LCP. Our LCP graphs include everything except for these images.
     */
    static isNotLowPriorityImageNode(node) {
      if (node.type !== "network") {
        return true;
      }
      const isImage = node.request.resourceType === "Image";
      const isLowPriority = node.request.priority === "Low" || node.request.priority === "VeryLow";
      return !isImage || !isLowPriority;
    }
    /**
     * Finds the NetworkNode corresponding to the LCP image in the dependency graph, if LCP was an image.
     */
    static findLcpNode(dependencyGraph, processedNavigation) {
      const lcp = processedNavigation.timestamps.largestContentfulPaint;
      if (!lcp) {
        return null;
      }
      const lcpEvent = processedNavigation.largestContentfulPaintEvt;
      if (lcpEvent?.args?.data?.type && lcpEvent.args.data.type !== "image") {
        return null;
      }
      const { lcpRequestId, lcpImageUrl } = processedNavigation;
      if (!lcpRequestId && !lcpImageUrl) {
        return null;
      }
      if (lcpRequestId) {
        const idMatches = [];
        dependencyGraph.traverse((node) => {
          if (node.type !== "network" || node.request.redirectDestination) {
            return;
          }
          if (node.request.finished === false || node.endTime < 0 || node.startTime > lcp) {
            return;
          }
          const baseRequestId = node.request.requestId.replace(/(:redirect|:duplicate)+$/, "");
          if (baseRequestId === lcpRequestId) {
            idMatches.push(node);
          }
        });
        if (idMatches.length) {
          idMatches.sort((a, b) => a.endTime - b.endTime);
          return idMatches[0];
        }
      }
      if (!lcpImageUrl) {
        return null;
      }
      const normalizedLcpUrl = stripUrlHash(lcpImageUrl);
      const lcpFrameId = lcpEvent?.args?.frame;
      const urlMatches = [];
      dependencyGraph.traverse((node) => {
        if (node.type !== "network" || node.request.redirectDestination) {
          return;
        }
        if (node.request.finished === false || node.endTime < 0 || node.startTime > lcp) {
          return;
        }
        if (lcpFrameId && node.request.frameId && node.request.frameId !== lcpFrameId) {
          return;
        }
        if (node.request.resourceType && node.request.resourceType !== "Image" && node.request.resourceType !== "Media") {
          return;
        }
        const matchesUrl = node.request.url === lcpImageUrl || stripUrlHash(node.request.url) === normalizedLcpUrl || Boolean(node.request.redirects?.some((r) => r.url === lcpImageUrl || stripUrlHash(r.url) === normalizedLcpUrl));
        if (matchesUrl) {
          urlMatches.push(node);
        }
      });
      if (!urlMatches.length) {
        return null;
      }
      urlMatches.sort((a, b) => a.endTime - b.endTime);
      return urlMatches[0];
    }
    static isSameFrameLcp(processedNavigation) {
      const { firstContentfulPaint: fcp, largestContentfulPaint: lcp } = processedNavigation.timestamps;
      if (!lcp) {
        return false;
      }
      return Math.abs(lcp - fcp) <= SAME_FRAME_TIMESTAMP_TOLERANCE_US;
    }
    static isSameFrameTextLcp(processedNavigation) {
      return _LargestContentfulPaint.isSameFrameLcp(processedNavigation) && processedNavigation.largestContentfulPaintEvt?.args?.data?.type === "text";
    }
    static getOptimisticGraph(dependencyGraph, processedNavigation) {
      const lcp = processedNavigation.timestamps.largestContentfulPaint;
      if (!lcp) {
        throw new LanternError("NO_LCP");
      }
      if (_LargestContentfulPaint.isSameFrameTextLcp(processedNavigation)) {
        return FirstContentfulPaint.getOptimisticGraph(dependencyGraph, processedNavigation);
      }
      const lcpNode = _LargestContentfulPaint.findLcpNode(dependencyGraph, processedNavigation);
      if (lcpNode) {
        const fcpOptimisticGraph = FirstContentfulPaint.getOptimisticGraph(dependencyGraph, processedNavigation);
        const criticalNodeIds = /* @__PURE__ */ new Set();
        fcpOptimisticGraph.traverse((node) => criticalNodeIds.add(node.id));
        criticalNodeIds.add(lcpNode.id);
        const initiatorScriptUrls = /* @__PURE__ */ new Set();
        lcpNode.traverse((node) => {
          if (node.type === "network" && node.request.resourceType === "Script") {
            initiatorScriptUrls.add(node.request.url);
          }
        }, (node) => node.getDependencies());
        if (initiatorScriptUrls.size) {
          dependencyGraph.traverse((node) => {
            if (node.type !== "cpu" || node.startTime > lcpNode.startTime) {
              return;
            }
            for (const url of node.getEvaluateScriptURLs()) {
              if (initiatorScriptUrls.has(url)) {
                criticalNodeIds.add(node.id);
                break;
              }
            }
          });
        }
        return dependencyGraph.cloneWithRelationships((node) => criticalNodeIds.has(node.id));
      }
      return FirstContentfulPaint.getFirstPaintBasedGraph(dependencyGraph, {
        cutoffTimestamp: lcp,
        treatNodeAsRenderBlocking: _LargestContentfulPaint.isNotLowPriorityImageNode
      });
    }
    static getPessimisticGraph(dependencyGraph, processedNavigation) {
      const lcp = processedNavigation.timestamps.largestContentfulPaint;
      if (!lcp) {
        throw new LanternError("NO_LCP");
      }
      if (_LargestContentfulPaint.isSameFrameTextLcp(processedNavigation)) {
        return FirstContentfulPaint.getPessimisticGraph(dependencyGraph, processedNavigation);
      }
      return FirstContentfulPaint.getFirstPaintBasedGraph(dependencyGraph, {
        cutoffTimestamp: lcp,
        treatNodeAsRenderBlocking: (_) => true,
        // For pessimistic LCP we'll include *all* layout nodes
        additionalCpuNodesToTreatAsRenderBlocking: (node) => node.didPerformLayout()
      });
    }
    static getEstimateFromSimulation(simulationResult, extras) {
      if (extras?.optimistic) {
        return simulationResult;
      }
      if (extras?.lcpNodeId && extras.fcpResult) {
        for (const [node, timing] of simulationResult.nodeTimings) {
          if (node.type === "network" && node.id === extras.lcpNodeId) {
            return {
              timeInMs: Math.max(timing.endTime, extras.fcpResult.pessimisticEstimate.timeInMs),
              nodeTimings: simulationResult.nodeTimings
            };
          }
        }
      }
      const nodeTimesNotOffscreenImages = Array.from(simulationResult.nodeTimings.entries()).filter((entry) => _LargestContentfulPaint.isNotLowPriorityImageNode(entry[0])).map((entry) => entry[1].endTime);
      return {
        timeInMs: Math.max(...nodeTimesNotOffscreenImages),
        nodeTimings: simulationResult.nodeTimings
      };
    }
    static compute(data, extras) {
      const fcpResult = extras?.fcpResult;
      if (!fcpResult) {
        throw new LanternError("FCP is required to calculate the LCP metric");
      }
      const lcpNode = _LargestContentfulPaint.isSameFrameLcp(data.processedNavigation) ? _LargestContentfulPaint.findLcpNode(data.graph, data.processedNavigation) : null;
      const metricResult = super.compute(data, { ...extras, lcpNodeId: lcpNode?.id });
      metricResult.timing = Math.max(metricResult.timing, fcpResult.timing);
      return metricResult;
    }
  };

  // ../te/package/models/trace/lantern/metrics/MaxPotentialFID.js
  var MaxPotentialFID = class _MaxPotentialFID extends Metric {
    static get coefficients() {
      return {
        intercept: 0,
        optimistic: 0.5,
        pessimistic: 0.5
      };
    }
    static getOptimisticGraph(dependencyGraph) {
      return dependencyGraph;
    }
    static getPessimisticGraph(dependencyGraph) {
      return dependencyGraph;
    }
    static getEstimateFromSimulation(simulation, extras) {
      if (!extras.fcpResult) {
        throw new LanternError("missing fcpResult");
      }
      const fcpTimeInMs = extras.optimistic ? extras.fcpResult.pessimisticEstimate.timeInMs : extras.fcpResult.optimisticEstimate.timeInMs;
      const timings = _MaxPotentialFID.getTimingsAfterFCP(simulation.nodeTimings, fcpTimeInMs);
      return {
        timeInMs: Math.max(...timings.map((timing) => timing.duration), 16),
        nodeTimings: simulation.nodeTimings
      };
    }
    static compute(data, extras) {
      const fcpResult = extras?.fcpResult;
      if (!fcpResult) {
        throw new LanternError("FCP is required to calculate the Max Potential FID metric");
      }
      return super.compute(data, extras);
    }
    static getTimingsAfterFCP(nodeTimings, fcpTimeInMs) {
      return Array.from(nodeTimings.entries()).filter(([node, timing]) => node.type === BaseNode.types.CPU && timing.endTime > fcpTimeInMs).map(([_, timing]) => timing);
    }
  };

  // ../te/package/models/trace/lantern/metrics/SpeedIndex.js
  var mobileSlow4GRtt = 150;
  var SpeedIndex = class _SpeedIndex extends Metric {
    static get coefficients() {
      return {
        // Note that the optimistic estimate is based on the real observed speed index rather than a
        // real lantern graph (and the final estimate will be Math.max(FCP, Speed Index)).
        intercept: 0,
        optimistic: 1.4,
        pessimistic: 0.4
      };
    }
    static getScaledCoefficients(rttMs) {
      const defaultCoefficients = this.coefficients;
      const defaultRttExcess = mobileSlow4GRtt - 30;
      const multiplier = Math.max((rttMs - 30) / defaultRttExcess, 0);
      return {
        intercept: defaultCoefficients.intercept * multiplier,
        optimistic: 0.5 + (defaultCoefficients.optimistic - 0.5) * multiplier,
        pessimistic: 0.5 + (defaultCoefficients.pessimistic - 0.5) * multiplier
      };
    }
    static getOptimisticGraph(dependencyGraph) {
      return dependencyGraph;
    }
    static getPessimisticGraph(dependencyGraph) {
      return dependencyGraph;
    }
    static getEstimateFromSimulation(simulationResult, extras) {
      if (!extras.fcpResult) {
        throw new LanternError("missing fcpResult");
      }
      if (extras.observedSpeedIndex === void 0) {
        throw new LanternError("missing observedSpeedIndex");
      }
      const fcpTimeInMs = extras.fcpResult.pessimisticEstimate.timeInMs;
      const estimate = extras.optimistic ? extras.observedSpeedIndex : _SpeedIndex.computeLayoutBasedSpeedIndex(simulationResult.nodeTimings, fcpTimeInMs);
      return {
        timeInMs: estimate,
        nodeTimings: simulationResult.nodeTimings
      };
    }
    static compute(data, extras) {
      const fcpResult = extras?.fcpResult;
      if (!fcpResult) {
        throw new LanternError("FCP is required to calculate the SpeedIndex metric");
      }
      const metricResult = super.compute(data, extras);
      metricResult.timing = Math.max(metricResult.timing, fcpResult.timing);
      return metricResult;
    }
    /**
     * Approximate speed index using layout events from the simulated node timings.
     * The layout-based speed index is the weighted average of the endTime of CPU nodes that contained
     * a 'Layout' task. log(duration) is used as the weight to stand for "significance" to the page.
     *
     * If no layout events can be found or the endTime of a CPU task is too early, FCP is used instead.
     *
     * This approach was determined after evaluating the accuracy/complexity tradeoff of many
     * different methods. Read more in the evaluation doc.
     *
     * @see https://docs.google.com/document/d/1qJWXwxoyVLVadezIp_Tgdk867G3tDNkkVRvUJSH3K1E/edit#
     */
    static computeLayoutBasedSpeedIndex(nodeTimings, fcpTimeInMs) {
      const layoutWeights = [];
      for (const [node, timing] of nodeTimings.entries()) {
        if (node.type !== BaseNode.types.CPU) {
          continue;
        }
        if (node.childEvents.some((x) => x.name === "Layout")) {
          const timingWeight = Math.max(Math.log2(timing.endTime - timing.startTime), 0);
          layoutWeights.push({ time: timing.endTime, weight: timingWeight });
        }
      }
      const totalWeightedTime = layoutWeights.map((evt) => evt.weight * Math.max(evt.time, fcpTimeInMs)).reduce((a, b) => a + b, 0);
      const totalWeight = layoutWeights.map((evt) => evt.weight).reduce((a, b) => a + b, 0);
      if (!totalWeight) {
        return fcpTimeInMs;
      }
      return totalWeightedTime / totalWeight;
    }
  };

  // ../te/package/models/trace/lantern/metrics/TBTUtils.js
  var TBTUtils_exports = {};
  __export(TBTUtils_exports, {
    BLOCKING_TIME_THRESHOLD: () => BLOCKING_TIME_THRESHOLD,
    calculateSumOfBlockingTime: () => calculateSumOfBlockingTime,
    calculateTbtImpactForEvent: () => calculateTbtImpactForEvent
  });
  var BLOCKING_TIME_THRESHOLD = 50;
  function calculateTbtImpactForEvent(event, startTimeMs, endTimeMs, topLevelEvent) {
    let threshold = BLOCKING_TIME_THRESHOLD;
    if (topLevelEvent) {
      threshold *= event.duration / topLevelEvent.duration;
    }
    if (event.duration < threshold) {
      return 0;
    }
    if (event.end < startTimeMs) {
      return 0;
    }
    if (event.start > endTimeMs) {
      return 0;
    }
    const clippedStart = Math.max(event.start, startTimeMs);
    const clippedEnd = Math.min(event.end, endTimeMs);
    const clippedDuration = clippedEnd - clippedStart;
    if (clippedDuration < threshold) {
      return 0;
    }
    return clippedDuration - threshold;
  }
  function calculateSumOfBlockingTime(topLevelEvents, startTimeMs, endTimeMs) {
    if (endTimeMs <= startTimeMs) {
      return 0;
    }
    let sumBlockingTime = 0;
    for (const event of topLevelEvents) {
      sumBlockingTime += calculateTbtImpactForEvent(event, startTimeMs, endTimeMs);
    }
    return sumBlockingTime;
  }

  // ../te/package/models/trace/lantern/metrics/TotalBlockingTime.js
  var TotalBlockingTime = class _TotalBlockingTime extends Metric {
    static get coefficients() {
      return {
        intercept: 0,
        optimistic: 0.5,
        pessimistic: 0.5
      };
    }
    static getOptimisticGraph(dependencyGraph) {
      return dependencyGraph;
    }
    static getPessimisticGraph(dependencyGraph) {
      return dependencyGraph;
    }
    static getEstimateFromSimulation(simulation, extras) {
      if (!extras.fcpResult) {
        throw new LanternError("missing fcpResult");
      }
      if (!extras.interactiveResult) {
        throw new LanternError("missing interactiveResult");
      }
      const fcpTimeInMs = extras.optimistic ? extras.fcpResult.pessimisticEstimate.timeInMs : extras.fcpResult.optimisticEstimate.timeInMs;
      const interactiveTimeMs = extras.optimistic ? extras.interactiveResult.optimisticEstimate.timeInMs : extras.interactiveResult.pessimisticEstimate.timeInMs;
      const minDurationMs = BLOCKING_TIME_THRESHOLD;
      const events = _TotalBlockingTime.getTopLevelEvents(simulation.nodeTimings, minDurationMs);
      return {
        timeInMs: calculateSumOfBlockingTime(events, fcpTimeInMs, interactiveTimeMs),
        nodeTimings: simulation.nodeTimings
      };
    }
    static compute(data, extras) {
      const fcpResult = extras?.fcpResult;
      if (!fcpResult) {
        throw new LanternError("FCP is required to calculate the TBT metric");
      }
      const interactiveResult = extras?.interactiveResult;
      if (!interactiveResult) {
        throw new LanternError("Interactive is required to calculate the TBT metric");
      }
      return super.compute(data, extras);
    }
    static getTopLevelEvents(nodeTimings, minDurationMs) {
      const events = [];
      for (const [node, timing] of nodeTimings.entries()) {
        if (node.type !== BaseNode.types.CPU) {
          continue;
        }
        if (timing.duration < minDurationMs) {
          continue;
        }
        events.push({
          start: timing.startTime,
          end: timing.endTime,
          duration: timing.duration
        });
      }
      return events;
    }
  };

  // ../te/package/models/trace/lantern/simulation/simulation.js
  var simulation_exports = {};
  __export(simulation_exports, {
    ConnectionPool: () => ConnectionPool,
    Constants: () => Constants,
    DNSCache: () => DNSCache,
    Simulator: () => Simulator,
    SimulatorTimingMap: () => SimulatorTimingMap,
    TCPConnection: () => TCPConnection
  });

  // ../te/package/models/trace/lantern/simulation/TCPConnection.js
  var INITIAL_CONGESTION_WINDOW = 10;
  var TCP_SEGMENT_SIZE = 1460;
  var TCPConnection = class _TCPConnection {
    warmed;
    ssl;
    multiplexed;
    rtt;
    throughput;
    serverLatency;
    _congestionWindow;
    h2OverflowBytesDownloaded;
    constructor(rtt, throughput, serverLatency = 0, ssl = true, multiplexed = false) {
      this.warmed = false;
      this.ssl = ssl;
      this.multiplexed = multiplexed;
      this.rtt = rtt;
      this.throughput = throughput;
      this.serverLatency = serverLatency;
      this._congestionWindow = INITIAL_CONGESTION_WINDOW;
      this.h2OverflowBytesDownloaded = 0;
    }
    static maximumSaturatedConnections(rtt, availableThroughput) {
      const roundTripsPerSecond = 1e3 / rtt;
      const bytesPerRoundTrip = TCP_SEGMENT_SIZE;
      const bytesPerSecond = roundTripsPerSecond * bytesPerRoundTrip;
      const minimumThroughputRequiredPerRequest = bytesPerSecond * 8;
      return Math.floor(availableThroughput / minimumThroughputRequiredPerRequest);
    }
    computeMaximumCongestionWindowInSegments() {
      const bytesPerSecond = this.throughput / 8;
      const secondsPerRoundTrip = this.rtt / 1e3;
      const bytesPerRoundTrip = bytesPerSecond * secondsPerRoundTrip;
      return Math.floor(bytesPerRoundTrip / TCP_SEGMENT_SIZE);
    }
    setThroughput(throughput) {
      this.throughput = throughput;
    }
    setCongestionWindow(congestion) {
      this._congestionWindow = congestion;
    }
    setWarmed(warmed) {
      this.warmed = warmed;
    }
    isMultiplexed() {
      return this.multiplexed;
    }
    get congestionWindow() {
      return this._congestionWindow;
    }
    /**
     * Sets the number of excess bytes that are available to this connection on future downloads, only
     * applies to multiplexed (H2/H3) connections.
     */
    setH2OverflowBytesDownloaded(bytes) {
      if (!this.multiplexed) {
        return;
      }
      this.h2OverflowBytesDownloaded = bytes;
    }
    clone() {
      return Object.assign(new _TCPConnection(this.rtt, this.throughput), this);
    }
    /**
     * Simulates a network download of a particular number of bytes over an optional maximum amount of time
     * and returns information about the ending state.
     *
     * See https://hpbn.co/building-blocks-of-tcp/#three-way-handshake and
     *  https://hpbn.co/transport-layer-security-tls/#tls-handshake for details.
     */
    simulateDownloadUntil(bytesToDownload, options) {
      const { timeAlreadyElapsed = 0, maximumTimeToElapse = Infinity, dnsResolutionTime = 0 } = options || {};
      if (this.multiplexed) {
        bytesToDownload -= this.h2OverflowBytesDownloaded;
      }
      const twoWayLatency = this.rtt;
      const oneWayLatency = twoWayLatency / 2;
      const maximumCongestionWindow = this.computeMaximumCongestionWindowInSegments();
      let handshakeAndRequest = oneWayLatency;
      if (!this.warmed) {
        handshakeAndRequest = // DNS lookup
        dnsResolutionTime + // SYN
        oneWayLatency + // SYN ACK
        oneWayLatency + // ACK + initial request
        oneWayLatency + // ClientHello/ServerHello assuming TLS False Start is enabled (https://istlsfastyet.com/#server-performance).
        (this.ssl ? twoWayLatency : 0);
      }
      let roundTrips = Math.ceil(handshakeAndRequest / twoWayLatency);
      let timeToFirstByte = handshakeAndRequest + this.serverLatency + oneWayLatency;
      if (this.warmed && this.multiplexed) {
        timeToFirstByte = 0;
      }
      const timeElapsedForTTFB = Math.max(timeToFirstByte - timeAlreadyElapsed, 0);
      const maximumDownloadTimeToElapse = maximumTimeToElapse - timeElapsedForTTFB;
      let congestionWindow = Math.min(this._congestionWindow, maximumCongestionWindow);
      let totalBytesDownloaded = 0;
      if (timeElapsedForTTFB > 0) {
        totalBytesDownloaded = congestionWindow * TCP_SEGMENT_SIZE;
      } else {
        roundTrips = 0;
      }
      let downloadTimeElapsed = 0;
      let bytesRemaining = bytesToDownload - totalBytesDownloaded;
      while (bytesRemaining > 0 && downloadTimeElapsed <= maximumDownloadTimeToElapse) {
        roundTrips++;
        downloadTimeElapsed += twoWayLatency;
        congestionWindow = Math.max(Math.min(maximumCongestionWindow, congestionWindow * 2), 1);
        const bytesDownloadedInWindow = congestionWindow * TCP_SEGMENT_SIZE;
        totalBytesDownloaded += bytesDownloadedInWindow;
        bytesRemaining -= bytesDownloadedInWindow;
      }
      const timeElapsed = timeElapsedForTTFB + downloadTimeElapsed;
      const extraBytesDownloaded = this.multiplexed ? Math.max(totalBytesDownloaded - bytesToDownload, 0) : 0;
      const bytesDownloaded = Math.max(Math.min(totalBytesDownloaded, bytesToDownload), 0);
      let connectionTiming;
      if (!this.warmed) {
        connectionTiming = {
          dnsResolutionTime,
          connectionTime: handshakeAndRequest - dnsResolutionTime,
          sslTime: this.ssl ? twoWayLatency : void 0,
          timeToFirstByte
        };
      } else if (this.multiplexed) {
        connectionTiming = {
          timeToFirstByte
        };
      } else {
        connectionTiming = {
          connectionTime: handshakeAndRequest,
          timeToFirstByte
        };
      }
      return {
        roundTrips,
        timeElapsed,
        bytesDownloaded,
        extraBytesDownloaded,
        congestionWindow,
        connectionTiming
      };
    }
  };

  // ../te/package/models/trace/lantern/simulation/ConnectionPool.js
  var DEFAULT_SERVER_RESPONSE_TIME = 30;
  var TLS_SCHEMES = ["https", "wss"];
  var CONNECTIONS_PER_ORIGIN = 6;
  var ConnectionPool = class {
    options;
    records;
    connectionsByOrigin;
    connectionsByRequest;
    _connectionsInUse;
    connectionReusedByRequestId;
    constructor(records, options) {
      this.options = options;
      this.records = records;
      this.connectionsByOrigin = /* @__PURE__ */ new Map();
      this.connectionsByRequest = /* @__PURE__ */ new Map();
      this._connectionsInUse = /* @__PURE__ */ new Set();
      this.connectionReusedByRequestId = NetworkAnalyzer.estimateIfConnectionWasReused(records, {
        forceCoarseEstimates: true
      });
      this.initializeConnections();
    }
    connectionsInUse() {
      return Array.from(this._connectionsInUse);
    }
    initializeConnections() {
      const connectionReused = this.connectionReusedByRequestId;
      const additionalRttByOrigin = this.options.additionalRttByOrigin;
      const serverResponseTimeByOrigin = this.options.serverResponseTimeByOrigin;
      const recordsByOrigin = NetworkAnalyzer.groupByOrigin(this.records);
      for (const [origin, requests] of recordsByOrigin.entries()) {
        const connections = [];
        const additionalRtt = additionalRttByOrigin.get(origin) || 0;
        const responseTime = serverResponseTimeByOrigin.get(origin) || DEFAULT_SERVER_RESPONSE_TIME;
        for (const request of requests) {
          if (connectionReused.get(request.requestId)) {
            continue;
          }
          const isTLS = TLS_SCHEMES.includes(request.parsedURL.scheme);
          const isMultiplexed = NetworkAnalyzer.isMultiplexedProtocol(request.protocol);
          const connection = new TCPConnection(this.options.rtt + additionalRtt, this.options.throughput, responseTime, isTLS, isMultiplexed);
          connections.push(connection);
        }
        if (!connections.length) {
          throw new LanternError(`Could not find a connection for origin: ${origin}`);
        }
        const minConnections = connections[0].isMultiplexed() ? 1 : CONNECTIONS_PER_ORIGIN;
        while (connections.length < minConnections) {
          connections.push(connections[0].clone());
        }
        this.connectionsByOrigin.set(origin, connections);
      }
    }
    findAvailableConnectionWithLargestCongestionWindow(connections) {
      let maxConnection = null;
      for (let i = 0; i < connections.length; i++) {
        const connection = connections[i];
        if (this._connectionsInUse.has(connection)) {
          continue;
        }
        const currentMax = maxConnection?.congestionWindow || -Infinity;
        if (connection.congestionWindow > currentMax) {
          maxConnection = connection;
        }
      }
      return maxConnection;
    }
    /**
     * This method finds an available connection to the origin specified by the network request or null
     * if no connection was available. If returned, connection will not be available for other network
     * records until release is called.
     */
    acquire(request) {
      if (this.connectionsByRequest.has(request)) {
        throw new LanternError("Record already has a connection");
      }
      const origin = request.parsedURL.securityOrigin;
      const connections = this.connectionsByOrigin.get(origin) || [];
      const connectionToUse = this.findAvailableConnectionWithLargestCongestionWindow(connections);
      if (!connectionToUse) {
        return null;
      }
      this._connectionsInUse.add(connectionToUse);
      this.connectionsByRequest.set(request, connectionToUse);
      return connectionToUse;
    }
    /**
     * Return the connection currently being used to fetch a request. If no connection
     * currently being used for this request, an error will be thrown.
     */
    acquireActiveConnectionFromRequest(request) {
      const activeConnection = this.connectionsByRequest.get(request);
      if (!activeConnection) {
        throw new LanternError("Could not find an active connection for request");
      }
      return activeConnection;
    }
    release(request) {
      const connection = this.connectionsByRequest.get(request);
      this.connectionsByRequest.delete(request);
      if (connection) {
        this._connectionsInUse.delete(connection);
      }
    }
  };

  // ../te/package/models/trace/lantern/simulation/Constants.js
  var DEVTOOLS_RTT_ADJUSTMENT_FACTOR = 3.75;
  var DEVTOOLS_THROUGHPUT_ADJUSTMENT_FACTOR = 0.9;
  var throttling = {
    DEVTOOLS_RTT_ADJUSTMENT_FACTOR,
    DEVTOOLS_THROUGHPUT_ADJUSTMENT_FACTOR,
    // These values align with WebPageTest's definition of "Fast 3G"
    // But offer similar characteristics to roughly the 75th percentile of 4G connections.
    mobileSlow4G: {
      rttMs: 150,
      throughputKbps: 1.6 * 1024,
      requestLatencyMs: 150 * DEVTOOLS_RTT_ADJUSTMENT_FACTOR,
      downloadThroughputKbps: 1.6 * 1024 * DEVTOOLS_THROUGHPUT_ADJUSTMENT_FACTOR,
      uploadThroughputKbps: 750 * DEVTOOLS_THROUGHPUT_ADJUSTMENT_FACTOR,
      cpuSlowdownMultiplier: 4
    },
    // These values partially align with WebPageTest's definition of "Regular 3G".
    // These values are meant to roughly align with Chrome UX report's 3G definition which are based
    // on HTTP RTT of 300-1400ms and downlink throughput of <700kbps.
    mobileRegular3G: {
      rttMs: 300,
      throughputKbps: 700,
      requestLatencyMs: 300 * DEVTOOLS_RTT_ADJUSTMENT_FACTOR,
      downloadThroughputKbps: 700 * DEVTOOLS_THROUGHPUT_ADJUSTMENT_FACTOR,
      uploadThroughputKbps: 700 * DEVTOOLS_THROUGHPUT_ADJUSTMENT_FACTOR,
      cpuSlowdownMultiplier: 4
    },
    // Using a "broadband" connection type
    // Corresponds to "Dense 4G 25th percentile" in https://docs.google.com/document/d/1Ft1Bnq9-t4jK5egLSOc28IL4TvR-Tt0se_1faTA4KTY/edit#heading=h.bb7nfy2x9e5v
    desktopDense4G: {
      rttMs: 40,
      throughputKbps: 10 * 1024,
      cpuSlowdownMultiplier: 1,
      requestLatencyMs: 0,
      // 0 means unset
      downloadThroughputKbps: 0,
      uploadThroughputKbps: 0
    }
  };
  var Constants = {
    throttling
  };

  // ../te/package/models/trace/lantern/simulation/DNSCache.js
  var DNS_RESOLUTION_RTT_MULTIPLIER = 2;
  var DNSCache = class _DNSCache {
    static rttMultiplier = DNS_RESOLUTION_RTT_MULTIPLIER;
    rtt;
    resolvedDomainNames;
    constructor({ rtt }) {
      this.rtt = rtt;
      this.resolvedDomainNames = /* @__PURE__ */ new Map();
    }
    getTimeUntilResolution(request, options) {
      const { requestedAt = 0, shouldUpdateCache = false } = options || {};
      const domain = request.parsedURL.host;
      const cacheEntry = this.resolvedDomainNames.get(domain);
      let timeUntilResolved = this.rtt * _DNSCache.rttMultiplier;
      if (cacheEntry) {
        const timeUntilCachedIsResolved = Math.max(cacheEntry.resolvedAt - requestedAt, 0);
        timeUntilResolved = Math.min(timeUntilCachedIsResolved, timeUntilResolved);
      }
      const resolvedAt = requestedAt + timeUntilResolved;
      if (shouldUpdateCache) {
        this.updateCacheResolvedAtIfNeeded(request, resolvedAt);
      }
      return timeUntilResolved;
    }
    updateCacheResolvedAtIfNeeded(request, resolvedAt) {
      const domain = request.parsedURL.host;
      const cacheEntry = this.resolvedDomainNames.get(domain) || { resolvedAt };
      cacheEntry.resolvedAt = Math.min(cacheEntry.resolvedAt, resolvedAt);
      this.resolvedDomainNames.set(domain, cacheEntry);
    }
    /**
     * Forcefully sets the DNS resolution time for a request.
     * Useful for testing and alternate execution simulations.
     */
    setResolvedAt(domain, resolvedAt) {
      this.resolvedDomainNames.set(domain, { resolvedAt });
    }
  };

  // ../te/package/models/trace/lantern/simulation/SimulationTimingMap.js
  var SimulatorTimingMap = class {
    nodeTimings;
    constructor() {
      this.nodeTimings = /* @__PURE__ */ new Map();
    }
    getNodes() {
      return Array.from(this.nodeTimings.keys());
    }
    setReadyToStart(node, values) {
      this.nodeTimings.set(node, values);
    }
    setInProgress(node, values) {
      const nodeTiming = {
        ...this.getQueued(node),
        startTime: values.startTime,
        timeElapsed: 0
      };
      this.nodeTimings.set(node, node.type === BaseNode.types.NETWORK ? { ...nodeTiming, timeElapsedOvershoot: 0, bytesDownloaded: 0 } : nodeTiming);
    }
    setCompleted(node, values) {
      const nodeTiming = {
        ...this.getInProgress(node),
        endTime: values.endTime,
        connectionTiming: values.connectionTiming
      };
      this.nodeTimings.set(node, nodeTiming);
    }
    setCpu(node, values) {
      const nodeTiming = {
        ...this.getCpuStarted(node),
        timeElapsed: values.timeElapsed
      };
      this.nodeTimings.set(node, nodeTiming);
    }
    setCpuEstimated(node, values) {
      const nodeTiming = {
        ...this.getCpuStarted(node),
        estimatedTimeElapsed: values.estimatedTimeElapsed
      };
      this.nodeTimings.set(node, nodeTiming);
    }
    setNetwork(node, values) {
      const nodeTiming = {
        ...this.getNetworkStarted(node),
        timeElapsed: values.timeElapsed,
        timeElapsedOvershoot: values.timeElapsedOvershoot,
        bytesDownloaded: values.bytesDownloaded
      };
      this.nodeTimings.set(node, nodeTiming);
    }
    setNetworkEstimated(node, values) {
      const nodeTiming = {
        ...this.getNetworkStarted(node),
        estimatedTimeElapsed: values.estimatedTimeElapsed
      };
      this.nodeTimings.set(node, nodeTiming);
    }
    getQueued(node) {
      const timing = this.nodeTimings.get(node);
      if (!timing) {
        throw new LanternError(`Node ${node.id} not yet queued`);
      }
      return timing;
    }
    getCpuStarted(node) {
      const timing = this.nodeTimings.get(node);
      if (!timing) {
        throw new LanternError(`Node ${node.id} not yet queued`);
      }
      if (!("startTime" in timing)) {
        throw new LanternError(`Node ${node.id} not yet started`);
      }
      if ("bytesDownloaded" in timing) {
        throw new LanternError(`Node ${node.id} timing not valid`);
      }
      return timing;
    }
    getNetworkStarted(node) {
      const timing = this.nodeTimings.get(node);
      if (!timing) {
        throw new LanternError(`Node ${node.id} not yet queued`);
      }
      if (!("startTime" in timing)) {
        throw new LanternError(`Node ${node.id} not yet started`);
      }
      if (!("bytesDownloaded" in timing)) {
        throw new LanternError(`Node ${node.id} timing not valid`);
      }
      return timing;
    }
    getInProgress(node) {
      const timing = this.nodeTimings.get(node);
      if (!timing) {
        throw new LanternError(`Node ${node.id} not yet queued`);
      }
      if (!("startTime" in timing)) {
        throw new LanternError(`Node ${node.id} not yet started`);
      }
      if (!("estimatedTimeElapsed" in timing)) {
        throw new LanternError(`Node ${node.id} not yet in progress`);
      }
      return timing;
    }
    getCompleted(node) {
      const timing = this.nodeTimings.get(node);
      if (!timing) {
        throw new LanternError(`Node ${node.id} not yet queued`);
      }
      if (!("startTime" in timing)) {
        throw new LanternError(`Node ${node.id} not yet started`);
      }
      if (!("estimatedTimeElapsed" in timing)) {
        throw new LanternError(`Node ${node.id} not yet in progress`);
      }
      if (!("endTime" in timing)) {
        throw new LanternError(`Node ${node.id} not yet completed`);
      }
      return timing;
    }
  };

  // ../te/package/models/trace/lantern/simulation/Simulator.js
  var defaultThrottling = Constants.throttling.mobileSlow4G;
  var DEFAULT_MAXIMUM_CONCURRENT_REQUESTS = 10;
  var DEFAULT_LAYOUT_TASK_MULTIPLIER = 0.5;
  var DEFAULT_MAXIMUM_CPU_TASK_DURATION = 1e4;
  var NodeState = {
    NotReadyToStart: 0,
    ReadyToStart: 1,
    InProgress: 2,
    Complete: 3
  };
  var PriorityStartTimePenalty = {
    VeryHigh: 0,
    High: 0.25,
    Medium: 0.5,
    Low: 1,
    VeryLow: 2
  };
  var ALL_SIMULATION_NODE_TIMINGS = /* @__PURE__ */ new Map();
  var Simulator = class _Simulator {
    static createSimulator(settings) {
      const { throttlingMethod, throttling: throttling2, precomputedLanternData, networkAnalysis } = settings;
      const options = {
        additionalRttByOrigin: networkAnalysis.additionalRttByOrigin,
        serverResponseTimeByOrigin: networkAnalysis.serverResponseTimeByOrigin,
        observedThroughput: networkAnalysis.throughput
      };
      if (precomputedLanternData) {
        options.additionalRttByOrigin = new Map(Object.entries(precomputedLanternData.additionalRttByOrigin));
        options.serverResponseTimeByOrigin = new Map(Object.entries(precomputedLanternData.serverResponseTimeByOrigin));
      }
      switch (throttlingMethod) {
        case "provided":
          options.rtt = networkAnalysis.rtt;
          options.throughput = networkAnalysis.throughput;
          options.cpuSlowdownMultiplier = 1;
          options.layoutTaskMultiplier = 1;
          break;
        case "devtools":
          if (throttling2) {
            options.rtt = throttling2.requestLatencyMs / Constants.throttling.DEVTOOLS_RTT_ADJUSTMENT_FACTOR;
            options.throughput = throttling2.downloadThroughputKbps * 1024 / Constants.throttling.DEVTOOLS_THROUGHPUT_ADJUSTMENT_FACTOR;
          }
          options.cpuSlowdownMultiplier = 1;
          options.layoutTaskMultiplier = 1;
          break;
        case "simulate":
          if (throttling2) {
            options.rtt = throttling2.rttMs;
            options.throughput = throttling2.throughputKbps * 1024;
            options.cpuSlowdownMultiplier = throttling2.cpuSlowdownMultiplier;
          }
          break;
        default:
          break;
      }
      return new _Simulator(options);
    }
    options;
    _rtt;
    throughput;
    maximumConcurrentRequests;
    cpuSlowdownMultiplier;
    layoutTaskMultiplier;
    cachedNodeListByStartPosition;
    nodeTimings;
    numberInProgressByType;
    nodes;
    dns;
    connectionPool;
    constructor(options) {
      this.options = Object.assign({
        rtt: defaultThrottling.rttMs,
        throughput: defaultThrottling.throughputKbps * 1024,
        maximumConcurrentRequests: DEFAULT_MAXIMUM_CONCURRENT_REQUESTS,
        cpuSlowdownMultiplier: defaultThrottling.cpuSlowdownMultiplier,
        layoutTaskMultiplier: DEFAULT_LAYOUT_TASK_MULTIPLIER,
        additionalRttByOrigin: /* @__PURE__ */ new Map(),
        serverResponseTimeByOrigin: /* @__PURE__ */ new Map()
      }, options);
      this._rtt = this.options.rtt;
      this.throughput = this.options.throughput;
      this.maximumConcurrentRequests = Math.max(Math.min(TCPConnection.maximumSaturatedConnections(this._rtt, this.throughput), this.options.maximumConcurrentRequests), 1);
      this.cpuSlowdownMultiplier = this.options.cpuSlowdownMultiplier;
      this.layoutTaskMultiplier = this.cpuSlowdownMultiplier * this.options.layoutTaskMultiplier;
      this.cachedNodeListByStartPosition = [];
      this.nodeTimings = new SimulatorTimingMap();
      this.numberInProgressByType = /* @__PURE__ */ new Map();
      this.nodes = {};
      this.dns = new DNSCache({ rtt: this._rtt });
      this.connectionPool = null;
      if (!Number.isFinite(this._rtt)) {
        throw new LanternError(`Invalid rtt ${this._rtt}`);
      }
      if (!Number.isFinite(this.throughput)) {
        throw new LanternError(`Invalid throughput ${this.throughput}`);
      }
    }
    get rtt() {
      return this._rtt;
    }
    initializeConnectionPool(graph) {
      const records = [];
      graph.getRootNode().traverse((node) => {
        if (node.type === BaseNode.types.NETWORK) {
          records.push(node.request);
        }
      });
      this.connectionPool = new ConnectionPool(records, this.options);
    }
    /**
     * Initializes the various state data structures such _nodeTimings and the _node Sets by state.
     */
    initializeAuxiliaryData() {
      this.nodeTimings = new SimulatorTimingMap();
      this.numberInProgressByType = /* @__PURE__ */ new Map();
      this.nodes = {};
      this.cachedNodeListByStartPosition = [];
      for (const state of Object.values(NodeState)) {
        this.nodes[state] = /* @__PURE__ */ new Set();
      }
    }
    numberInProgress(type) {
      return this.numberInProgressByType.get(type) || 0;
    }
    markNodeAsReadyToStart(node, queuedTime) {
      const nodeStartPosition = _Simulator.computeNodeStartPosition(node);
      const firstNodeIndexWithGreaterStartPosition = this.cachedNodeListByStartPosition.findIndex((candidate) => _Simulator.computeNodeStartPosition(candidate) > nodeStartPosition);
      const insertionIndex = firstNodeIndexWithGreaterStartPosition === -1 ? this.cachedNodeListByStartPosition.length : firstNodeIndexWithGreaterStartPosition;
      this.cachedNodeListByStartPosition.splice(insertionIndex, 0, node);
      this.nodes[NodeState.ReadyToStart].add(node);
      this.nodes[NodeState.NotReadyToStart].delete(node);
      this.nodeTimings.setReadyToStart(node, { queuedTime });
    }
    markNodeAsInProgress(node, startTime) {
      const indexOfNodeToStart = this.cachedNodeListByStartPosition.indexOf(node);
      this.cachedNodeListByStartPosition.splice(indexOfNodeToStart, 1);
      this.nodes[NodeState.InProgress].add(node);
      this.nodes[NodeState.ReadyToStart].delete(node);
      if (!(node.type === BaseNode.types.NETWORK && node.isConnectionless)) {
        this.numberInProgressByType.set(node.type, this.numberInProgress(node.type) + 1);
      }
      this.nodeTimings.setInProgress(node, { startTime });
    }
    markNodeAsComplete(node, endTime, connectionTiming) {
      this.nodes[NodeState.Complete].add(node);
      this.nodes[NodeState.InProgress].delete(node);
      if (!(node.type === BaseNode.types.NETWORK && node.isConnectionless)) {
        this.numberInProgressByType.set(node.type, this.numberInProgress(node.type) - 1);
      }
      this.nodeTimings.setCompleted(node, { endTime, connectionTiming });
      for (const dependent of node.getDependents()) {
        const dependencies = dependent.getDependencies();
        if (dependencies.some((dep) => !this.nodes[NodeState.Complete].has(dep))) {
          continue;
        }
        this.markNodeAsReadyToStart(dependent, endTime);
      }
    }
    acquireConnection(request) {
      return this.connectionPool.acquire(request);
    }
    getNodesSortedByStartPosition() {
      return Array.from(this.cachedNodeListByStartPosition);
    }
    startNodeIfPossible(node, totalElapsedTime) {
      if (node.type === BaseNode.types.CPU) {
        if (this.numberInProgress(node.type) === 0) {
          this.markNodeAsInProgress(node, totalElapsedTime);
        }
        return;
      }
      if (node.type !== BaseNode.types.NETWORK) {
        throw new LanternError("Unsupported");
      }
      if (!node.isConnectionless) {
        const numberOfActiveRequests = this.numberInProgress(node.type);
        if (numberOfActiveRequests >= this.maximumConcurrentRequests) {
          return;
        }
        const connection = this.acquireConnection(node.request);
        if (!connection) {
          return;
        }
        if (this.nodeTimings.getQueued(node).queuedTime === totalElapsedTime) {
          connection.setH2OverflowBytesDownloaded(0);
        }
      }
      this.markNodeAsInProgress(node, totalElapsedTime);
    }
    /**
     * Updates each connection in use with the available throughput based on the number of network requests
     * currently in flight.
     */
    updateNetworkCapacity() {
      const inFlight = this.numberInProgress(BaseNode.types.NETWORK);
      if (inFlight === 0) {
        return;
      }
      for (const connection of this.connectionPool.connectionsInUse()) {
        connection.setThroughput(this.throughput / inFlight);
      }
    }
    /**
     * Estimates the number of milliseconds remaining given current conditions before the node is complete.
     */
    estimateTimeRemaining(node) {
      if (node.type === BaseNode.types.CPU) {
        return this.estimateCPUTimeRemaining(node);
      }
      if (node.type === BaseNode.types.NETWORK) {
        return this.estimateNetworkTimeRemaining(node);
      }
      throw new LanternError("Unsupported");
    }
    estimateCPUTimeRemaining(cpuNode) {
      const timingData = this.nodeTimings.getCpuStarted(cpuNode);
      const multiplier = cpuNode.didPerformLayout() ? this.layoutTaskMultiplier : this.cpuSlowdownMultiplier;
      const totalDuration = Math.min(Math.round(cpuNode.duration / 1e3 * multiplier), DEFAULT_MAXIMUM_CPU_TASK_DURATION);
      const estimatedTimeElapsed = totalDuration - timingData.timeElapsed;
      this.nodeTimings.setCpuEstimated(cpuNode, { estimatedTimeElapsed });
      return estimatedTimeElapsed;
    }
    estimateNetworkTimeRemaining(networkNode) {
      const request = networkNode.request;
      const timingData = this.nodeTimings.getNetworkStarted(networkNode);
      let timeElapsed = 0;
      if (networkNode.fromDiskCache) {
        const sizeInMb = (request.resourceSize || 0) / 1024 / 1024;
        timeElapsed = 8 + 20 * sizeInMb - timingData.timeElapsed;
      } else if (networkNode.isNonNetworkProtocol) {
        const sizeInMb = (request.resourceSize || 0) / 1024 / 1024;
        timeElapsed = 2 + 10 * sizeInMb - timingData.timeElapsed;
      } else {
        const connection = this.connectionPool.acquireActiveConnectionFromRequest(request);
        const dnsResolutionTime = this.dns.getTimeUntilResolution(request, {
          requestedAt: timingData.startTime,
          shouldUpdateCache: true
        });
        const timeAlreadyElapsed = timingData.timeElapsed;
        const calculation = connection.simulateDownloadUntil(request.transferSize - timingData.bytesDownloaded, { timeAlreadyElapsed, dnsResolutionTime, maximumTimeToElapse: Infinity });
        timeElapsed = calculation.timeElapsed;
      }
      const estimatedTimeElapsed = timeElapsed + timingData.timeElapsedOvershoot;
      this.nodeTimings.setNetworkEstimated(networkNode, { estimatedTimeElapsed });
      return estimatedTimeElapsed;
    }
    /**
     * Computes and returns the minimum estimated completion time of the nodes currently in progress.
     */
    findNextNodeCompletionTime() {
      let minimumTime = Infinity;
      for (const node of this.nodes[NodeState.InProgress]) {
        minimumTime = Math.min(minimumTime, this.estimateTimeRemaining(node));
      }
      return minimumTime;
    }
    /**
     * Given a time period, computes the progress toward completion that the node made during that time.
     */
    updateProgressMadeInTimePeriod(node, timePeriodLength, totalElapsedTime) {
      const timingData = this.nodeTimings.getInProgress(node);
      const isFinished = timingData.estimatedTimeElapsed === timePeriodLength;
      if (node.type === BaseNode.types.CPU || node.isConnectionless) {
        if (isFinished) {
          this.markNodeAsComplete(node, totalElapsedTime);
        } else {
          timingData.timeElapsed += timePeriodLength;
        }
        return;
      }
      if (node.type !== BaseNode.types.NETWORK) {
        throw new LanternError("Unsupported");
      }
      if (!("bytesDownloaded" in timingData)) {
        throw new LanternError("Invalid timing data");
      }
      const request = node.request;
      const connection = this.connectionPool.acquireActiveConnectionFromRequest(request);
      const dnsResolutionTime = this.dns.getTimeUntilResolution(request, {
        requestedAt: timingData.startTime,
        shouldUpdateCache: true
      });
      const bytesToDownload = request.transferSize - timingData.bytesDownloaded;
      const h2OverflowBytesUsed = connection.isMultiplexed() ? Math.min(bytesToDownload, connection.h2OverflowBytesDownloaded) : 0;
      const calculation = connection.simulateDownloadUntil(bytesToDownload, {
        dnsResolutionTime,
        timeAlreadyElapsed: timingData.timeElapsed,
        maximumTimeToElapse: timePeriodLength - timingData.timeElapsedOvershoot
      });
      connection.setCongestionWindow(calculation.congestionWindow);
      connection.setH2OverflowBytesDownloaded(calculation.extraBytesDownloaded);
      if (isFinished) {
        connection.setWarmed(true);
        this.connectionPool.release(request);
        this.markNodeAsComplete(node, totalElapsedTime, calculation.connectionTiming);
      } else {
        timingData.timeElapsed += calculation.timeElapsed;
        timingData.timeElapsedOvershoot += calculation.timeElapsed - timePeriodLength;
        timingData.bytesDownloaded += calculation.bytesDownloaded + h2OverflowBytesUsed;
      }
    }
    computeFinalNodeTimings() {
      const completeNodeTimingEntries = this.nodeTimings.getNodes().map((node) => {
        return [node, this.nodeTimings.getCompleted(node)];
      });
      completeNodeTimingEntries.sort((a, b) => a[1].startTime - b[1].startTime);
      const nodeTimingEntries = completeNodeTimingEntries.map(([node, timing]) => {
        return [
          node,
          {
            startTime: timing.startTime,
            endTime: timing.endTime,
            queuedTime: timing.queuedTime,
            duration: timing.endTime - timing.startTime
          }
        ];
      });
      return {
        nodeTimings: new Map(nodeTimingEntries),
        completeNodeTimings: new Map(completeNodeTimingEntries)
      };
    }
    getOptions() {
      return this.options;
    }
    /**
     * Estimates the time taken to process all of the graph's nodes, returns the overall time along with
     * each node annotated by start/end times.
     *
     * Simulator/connection pool are allowed to deviate from what was
     * observed in the trace/devtoolsLog and start requests as soon as they are queued (i.e. do not
     * wait around for a warm connection to be available if the original request was fetched on a warm
     * connection).
     */
    simulate(graph, options) {
      if (BaseNode.findCycle(graph)) {
        throw new LanternError("Cannot simulate graph with cycle");
      }
      options = Object.assign({
        label: void 0
      }, options);
      this.dns = new DNSCache({ rtt: this._rtt });
      this.initializeConnectionPool(graph);
      this.initializeAuxiliaryData();
      const nodesNotReadyToStart = this.nodes[NodeState.NotReadyToStart];
      const nodesReadyToStart = this.nodes[NodeState.ReadyToStart];
      const nodesInProgress = this.nodes[NodeState.InProgress];
      const rootNode = graph.getRootNode();
      rootNode.traverse((node) => nodesNotReadyToStart.add(node));
      let totalElapsedTime = 0;
      let iteration = 0;
      this.markNodeAsReadyToStart(rootNode, totalElapsedTime);
      while (nodesReadyToStart.size || nodesInProgress.size) {
        for (const node of this.getNodesSortedByStartPosition()) {
          this.startNodeIfPossible(node, totalElapsedTime);
        }
        if (!nodesInProgress.size) {
          throw new LanternError("Failed to start a node");
        }
        this.updateNetworkCapacity();
        const minimumTime = this.findNextNodeCompletionTime();
        totalElapsedTime += minimumTime;
        if (!Number.isFinite(minimumTime) || iteration > 1e5) {
          throw new LanternError("Simulation failed, depth exceeded");
        }
        iteration++;
        for (const node of nodesInProgress) {
          this.updateProgressMadeInTimePeriod(node, minimumTime, totalElapsedTime);
        }
      }
      const { nodeTimings, completeNodeTimings } = this.computeFinalNodeTimings();
      ALL_SIMULATION_NODE_TIMINGS.set(options.label || "unlabeled", completeNodeTimings);
      return {
        timeInMs: totalElapsedTime,
        nodeTimings
      };
    }
    computeWastedMsFromWastedBytes(wastedBytes) {
      const { throughput, observedThroughput } = this.options;
      const bitsPerSecond = throughput === 0 ? observedThroughput : throughput;
      if (bitsPerSecond === 0) {
        return 0;
      }
      const wastedBits = wastedBytes * 8;
      const wastedMs = wastedBits / bitsPerSecond * 1e3;
      return Math.round(wastedMs / 10) * 10;
    }
    /**
     * Lighthouse's asset-saver reads this map. TraceProcessor clears it after
     * every parse and on reset() so it does not retain the Lantern dependency graph.
     */
    static get allNodeTimings() {
      return ALL_SIMULATION_NODE_TIMINGS;
    }
    /**
     * We attempt to start nodes by their observed start time using the request priority as a tie breaker.
     * When simulating, just because a low priority image started 5ms before a high priority image doesn't mean
     * it would have happened like that when the network was slower.
     */
    static computeNodeStartPosition(node) {
      if (node.type === "cpu") {
        return node.startTime;
      }
      return node.startTime + (PriorityStartTimePenalty[node.request.priority] * 1e3 * 1e3 || 0);
    }
  };

  // ../te/package/models/trace/lantern/types/types.js
  var types_exports = {};
  __export(types_exports, {
    NetworkRequestTypes: () => NetworkRequestTypes
  });

  // ../te/package/models/trace/lantern/types/Lantern.js
  var NetworkRequestTypes = {
    XHR: "XHR",
    Fetch: "Fetch",
    EventSource: "EventSource",
    Script: "Script",
    Stylesheet: "Stylesheet",
    Image: "Image",
    Media: "Media",
    Font: "Font",
    Document: "Document",
    TextTrack: "TextTrack",
    WebSocket: "WebSocket",
    Other: "Other",
    Manifest: "Manifest",
    SignedExchange: "SignedExchange",
    Ping: "Ping",
    Preflight: "Preflight",
    CSPViolationReport: "CSPViolationReport",
    EmailVerification: "EmailVerification",
    Prefetch: "Prefetch",
    FedCM: "FedCM"
  };
  return __toCommonJS(lantern_exports);
})();
