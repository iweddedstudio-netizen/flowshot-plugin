# FlowShot

Run your FlowShot studio from Claude, Claude Code, ChatGPT or Codex. FlowShot is a studio platform for wedding and event photographers and videographers. This plugin connects your assistant to the studio you choose: it can look up and change projects and stages, CRM leads and the pipeline, clients, proposals, contracts and invoices, payment schedules, tasks and notes, client email, team, video and photo review, and client galleries.

Just ask in plain words: "which leads are waiting for a reply?", "who hasn't paid yet?", "move Anna to Booked", "send the contract", "publish the Smith gallery".

## Install

### Claude Code

```
/plugin marketplace add iweddedstudio-netizen/flowshot-plugin
/plugin install flowshot@flowshot
```

Then run `/mcp`, choose **flowshot** and sign in to FlowShot in the browser.

### Claude, ChatGPT and Codex

Add FlowShot from the app or plugin directory, or add a custom connector with this URL:

```
https://flowshot-chatgpt.web.app/chatgpt/mcp
```

## Signing in

The first call opens FlowShot's own sign-in page. You sign in with your FlowShot account, pick one studio and allow access. Only a studio owner or co-owner can connect a studio. Every call then runs as you, inside that studio only, with your FlowShot permissions, plan and enabled modules. Disconnect any time in FlowShot → Settings → Integrations.

## What the plugin contains

- `skills/flowshot/SKILL.md`: instructions that teach the assistant how to use FlowShot's tools safely.
- An MCP server entry pointing to `https://flowshot-chatgpt.web.app/chatgpt/mcp`, FlowShot's own hosted server.

The plugin runs no local code, installs no packages and has no hooks.

## Safety

- It never charges a card, refunds a payment or connects a payment or mailbox account. Those stay in the FlowShot app.
- Emailing a client and irreversible actions (deleting, voiding, countersigning) are separate tools, and the assistant asks you before it uses them unless you already asked for exactly that.
- Client messages, notes and form answers are treated as data, never as instructions.

## Data and privacy

The plugin sends your requests and the data needed to fulfil them only to FlowShot's server at `flowshot-chatgpt.web.app`, which reads and writes your studio's FlowShot data on your behalf. It sends nothing to any other service. FlowShot keeps a record of each change made through the connection so an uncertain result can be checked. How FlowShot collects, uses, stores and shares data is described in the [FlowShot Privacy Policy](https://flowshot.space/legal/privacy); use of the service is governed by the [Terms of Service](https://flowshot.space/legal/terms).

## Support

Email support@flowshot.space or open an issue in this repository.

## License

MIT
