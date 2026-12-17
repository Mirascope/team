import test from "node:test";
import assert from "node:assert/strict";
import { workspaceIdentity } from "../src/identity.ts";
test("only verified Mirascope Workspace identities qualify", () => {
  const claims = {sub:"1234",email:"anyone@mirascope.com",email_verified:true,hd:"mirascope.com"};
  assert.deepEqual(workspaceIdentity(claims), {id:"g-1234",name:"anyone",picture:null,confirmed:false});
  for (const bad of [{email_verified:false},{email:"a@example.com"},{email:"a@mirascope.com.example.org"},{hd:undefined},{hd:"example.com"},{sub:""}]) {
    assert.equal(workspaceIdentity({...claims,...bad}),null);
  }
});
