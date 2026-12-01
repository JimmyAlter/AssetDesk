// POST /api/assets/checkin: inventory from agent/Send-AssetCheckin.ps1,
// authenticated with the shared AGENT_TOKEN instead of a user session.
const test = require('node:test')
const assert = require('node:assert/strict')
const { setup } = require('./helpers')

const ctx = setup()
const AGENT_TOKEN = 'agent-test-token'
let agent

test.before(async () => {
  agent = await ctx.serve(ctx.app.createApp({ agentToken: AGENT_TOKEN }))
})

const checkin = (body, token = AGENT_TOKEN) =>
  agent('POST', '/api/assets/checkin', { body, headers: token ? { 'X-Agent-Token': token } : {} })

const PAYLOAD = {
  hostname: 'ws-0042',
  serial: 'PF3XYZ12',
  manufacturer: 'LENOVO',
  model: 'ThinkPad T14 Gen 3',
  type: 'Laptop',
  os: 'Microsoft Windows 11 Pro 10.0.22631',
  cpu: '12th Gen Intel(R) Core(TM) i5-1245U',
  ramGb: 16,
  disks: [{ name: 'C:', sizeGb: 476.3, freeGb: 210.1 }],
  loggedInUser: 'CORP\\jdoe',
  ipAddresses: ['10.0.4.17'],
  macAddresses: ['8C-16-45-AA-BB-CC'],
}

test('check-in is off when the server has no AGENT_TOKEN', async () => {
  const res = await ctx.request('POST', '/api/assets/checkin', {
    body: PAYLOAD, headers: { 'X-Agent-Token': 'anything' },
  })
  assert.equal(res.status, 503)
})

test('check-in needs the agent token, not a user session', async () => {
  assert.equal((await checkin(PAYLOAD, null)).status, 401)
  assert.equal((await checkin(PAYLOAD, 'wrong')).status, 401)
  const withJwt = await agent('POST', '/api/assets/checkin', { token: ctx.tokens.admin, body: PAYLOAD })
  assert.equal(withJwt.status, 401)
})

test('first check-in creates the asset, the next one updates it by serial', async () => {
  const created = await checkin(PAYLOAD)
  assert.equal(created.status, 201)
  assert.equal(created.body.tag, 'WS-0042')
  assert.equal(created.body.name, 'LENOVO ThinkPad T14 Gen 3')
  assert.equal(created.body.type, 'Laptop')
  assert.equal(created.body.assigned_to, 'CORP\\jdoe')
  assert.equal(created.body.ram_gb, 16)
  assert.deepEqual(JSON.parse(created.body.disks), PAYLOAD.disks)

  const updated = await checkin({ ...PAYLOAD, hostname: 'ws-0042-renamed', ramGb: 32 })
  assert.equal(updated.status, 200)
  assert.equal(updated.body.id, created.body.id)
  assert.equal(updated.body.hostname, 'ws-0042-renamed')
  assert.equal(updated.body.ram_gb, 32)
  assert.equal(updated.body.tag, 'WS-0042', 'the tag stays put')

  const list = await ctx.request('GET', '/api/assets', { token: ctx.tokens.admin })
  assert.equal(list.body.filter((a) => a.serial === PAYLOAD.serial).length, 1)
})

test('placeholder serials fall back to the hostname', async () => {
  const body = { ...PAYLOAD, hostname: 'clone-01', serial: 'To be filled by O.E.M.' }
  const first = await checkin(body)
  assert.equal(first.status, 201)
  assert.equal(first.body.serial, null)
  const second = await checkin(body)
  assert.equal(second.status, 200)
  assert.equal(second.body.id, first.body.id)
})

test('check-in input is validated', async () => {
  assert.equal((await checkin({ ...PAYLOAD, hostname: '' })).status, 400)
  assert.equal((await checkin({ ...PAYLOAD, ramGb: 'lots' })).status, 400)
  assert.equal((await checkin({ ...PAYLOAD, disks: [{ name: 'C:' }] })).status, 400)
  assert.equal((await checkin({ ...PAYLOAD, ipAddresses: 'not-a-list' })).status, 400)
  assert.equal((await checkin({ ...PAYLOAD, model: 'x'.repeat(201) })).status, 400)
})
