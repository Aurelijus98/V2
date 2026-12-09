// Body sent to the age-gate webhook before a new identity is saved.
function(ctx) {
  traits: ctx.identity.traits,
  flow_id: ctx.flow.id,
}
