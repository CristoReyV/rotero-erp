import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readInviteHash, validateNewPassword } from './accountPassword.ts';

test('accepts a single opaque token_hash, not a session fragment or ambiguous input', () => {
    const fake = 'example_only_not_an_actual_token';
    assert.equal(readInviteHash('#token_hash=' + fake), fake);
    assert.equal(readInviteHash('#access_token=' + fake), null);
    assert.equal(readInviteHash('#token_hash=' + fake + '&access_token=' + fake), null);
    assert.equal(readInviteHash('#token_hash=' + fake + '&token_hash=' + fake), null);
    assert.equal(readInviteHash('#token_hash=short'), null);
    assert.equal(readInviteHash('#token_hash=' + fake + '%0A'), null);
});

test('requires length and exact confirmation without silently trimming passwords', () => {
    assert.notEqual(validateNewPassword('short', 'short'), null);
    assert.notEqual(validateNewPassword('a-valid-long-password ', 'a-valid-long-password'), null);
    assert.equal(validateNewPassword('a-valid-long-password ', 'a-valid-long-password '), null);
});
