// Deploys the app's hubs: the world, matchmaker and session starters, plus this repository's
// rating, rooms, room and ranked. Made by make-deploy.ps1; paste it into the DevTools console of a
// Studio page (see hubs/README.md). It builds first and goes live only if the build succeeds.
// This file holds the hubs' secret seeds: do not share or commit it.
(async () => {
  const API = 'https://ck-va.dev.crowdedkingdoms.com/graphql';
  const APP = '__APP_ID__';
  const HUBS = __HUBS__;
  const STARTERS = ['world', 'matchmaker', 'session'];

  // Studio's cookie session needs its CSRF cookie echoed as a header.
  const csrf = decodeURIComponent(document.cookie.match(/(?:^|; )ck_csrf=([^;]*)/)[1]);
  const gql = async (query, variables) => {
    const r = await (await fetch(API, {
      method: 'POST', credentials: 'include',
      headers: { 'content-type': 'application/json', 'X-CSRF-Token': csrf },
      body: JSON.stringify({ query, variables }) })).json();
    if (r.errors) throw new Error(JSON.stringify(r.errors));
    return r.data;
  };

  // 1) The starters this app keeps, and the platform's manifest entries for them.
  const pack = (await gql(`query($a:BigInt!){ execStarters(appId:$a){ manifestJson
    starters{ crate nodeType files{ path content } } } }`, { a: APP })).execStarters;
  const starters = pack.starters.filter(s => STARTERS.includes(s.nodeType))
    .map(s => ({ name: s.crate, files: s.files }));
  const manifest = JSON.parse(pack.manifestJson);
  manifest.types = Object.fromEntries(STARTERS.map(t => [t, manifest.types[t]]));
  Object.assign(manifest.types, HUBS.types);

  // 2) Build every crate to WebAssembly. Nothing goes live yet.
  const build = (await gql(`mutation($i:ExecBuildInput!){ execBuild(input:$i){ buildId status } }`,
    { i: { appId: APP, crates: [...starters, ...HUBS.crates] } })).execBuild;
  let status;
  do {
    await new Promise(r => setTimeout(r, 10000));
    status = (await gql(`query($a:BigInt!,$b:String!){ execBuildStatus(appId:$a,buildId:$b){ status log } }`,
      { a: APP, b: build.buildId })).execBuildStatus;
    console.log('build', status.status);
  } while (!['succeeded', 'failed'].includes(status.status));
  if (status.status === 'failed') { console.log(status.log); return; }

  // 3) Deploy: creates and activates the next version (goes live).
  const deployed = await gql(`mutation($i:ExecDeployInput!){ execDeploy(input:$i){ version } }`,
    { i: { appId: APP, buildId: build.buildId, manifestJson: JSON.stringify(manifest) } });
  console.log('live: version', deployed.execDeploy.version);
})();
