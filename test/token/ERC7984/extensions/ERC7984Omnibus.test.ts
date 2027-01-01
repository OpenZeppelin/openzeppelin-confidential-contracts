import { $ERC7984OmnibusMock } from '../../../../types/contracts-exposed/mocks/token/ERC7984/extensions/ERC7984OmnibusMock.sol/$ERC7984OmnibusMock';
import { getAcl } from '../../../helpers/acl';
import { setOperator } from '../../../helpers/erc7984';
import { callAndGetResult, callAndGetResultFromEmitter } from '../../../helpers/event';
import { shouldBehaveLikeERC7984 } from '../ERC7984.behavior';
import { FhevmType } from '@fhevm/hardhat-plugin';
import { anyValue } from '@nomicfoundation/hardhat-chai-matchers/withArgs';
import { expect } from 'chai';
import { ethers, fhevm } from 'hardhat';

const name = 'OmnibusToken';
const symbol = 'OBT';
const decimals = 6;

describe('ERC7984Omnibus', function () {
  beforeEach(async function () {
    const [holder, recipient, operator, subaccount] = await ethers.getSigners();
    const token = (await ethers.deployContract('$ERC7984OmnibusMock', [name, symbol])) as any as $ERC7984OmnibusMock;
    const acl = (await getAcl()).connect(holder);
    Object.assign(this, { token, acl, holder, recipient, operator, subaccount });

    await this.token['$_mint(address,uint64)'](this.holder.address, 1000);
  });

  for (const transferFrom of [true, false]) {
    describe(`omnibus ${transferFrom ? 'transferFrom' : 'transfer'}`, function () {
      for (const withProof of [true, false]) {
        describe(withProof ? 'with transfer proof' : 'without transfer proof', function () {
          beforeEach(async function () {
            if (transferFrom) {
              await setOperator(this.token, this.holder, this.operator.address, 999999999999);
            }
          });

          it('normal transfer', async function () {
            const caller = transferFrom ? this.operator : this.holder;

            let encryptedInputWithProof;
            let encryptedInput: { handles: any[] } = { handles: [] };
            if (withProof) {
              encryptedInputWithProof = await fhevm
                .createEncryptedInput(this.token.target, caller.address)
                .addAddress(this.holder.address)
                .addAddress(this.subaccount.address)
                .add64(100)
                .encrypt();
            } else {
              let tx = await this.token.connect(caller).createEncryptedAddress(this.holder.address);
              encryptedInput.handles.push(
                (await tx.wait()).logs.filter((log: any) => log.fragment?.name === 'EncryptedAddressCreated')[0]
                  .args[0],
              );

              tx = await this.token.connect(caller).createEncryptedAddress(this.subaccount);
              encryptedInput.handles.push(
                (await tx.wait()).logs.filter((log: any) => log.fragment?.name === 'EncryptedAddressCreated')[0]
                  .args[0],
              );

              tx = await this.token.connect(caller).createEncryptedAmount(100);
              encryptedInput.handles.push(
                (await tx.wait()).logs.filter((log: any) => log.fragment?.name === 'EncryptedAmountCreated')[0].args[0],
              );
            }

            const args = [
              this.recipient.address,
              (withProof ? encryptedInputWithProof : encryptedInput)?.handles[0],
              (withProof ? encryptedInputWithProof : encryptedInput)?.handles[1],
              (withProof ? encryptedInputWithProof : encryptedInput)?.handles[2],
            ];
            if (transferFrom) {
              args.unshift(this.holder.address);
            }
            // An empty input proof makes the token use the handles as existing handles the caller must be allowed to use.
            args.push(withProof ? encryptedInputWithProof?.inputProof : '0x');

            const tx = await doConfidentialTransferOmnibus(this.token.connect(caller), transferFrom, args);

            const omnibusConfidentialTransferEvent = (await tx.wait()).logs.filter(
              (log: any) => log.fragment?.name === 'OmnibusConfidentialTransfer',
            )[0];
            expect(omnibusConfidentialTransferEvent.args[0]).to.equal(this.holder.address);
            expect(omnibusConfidentialTransferEvent.args[1]).to.equal(this.recipient.address);

            await expect(
              fhevm.userDecryptEaddress(omnibusConfidentialTransferEvent.args[2], this.token.target, this.holder),
            ).to.eventually.equal(this.holder.address);
            await expect(
              fhevm.userDecryptEaddress(omnibusConfidentialTransferEvent.args[3], this.token.target, this.holder),
            ).to.eventually.equal(this.subaccount.address);

            await expect(
              fhevm.userDecryptEuint(
                FhevmType.euint64,
                omnibusConfidentialTransferEvent.args[4],
                this.token.target,
                this.holder,
              ),
            ).to.eventually.equal(100);

            await expect(
              this.acl.isAllowed(omnibusConfidentialTransferEvent.args[2], this.holder),
            ).to.eventually.be.true;
            await expect(
              this.acl.isAllowed(omnibusConfidentialTransferEvent.args[2], this.recipient),
            ).to.eventually.be.true;
          });

          it('transfer more than balance', async function () {
            const caller = transferFrom ? this.operator : this.holder;

            let encryptedInputWithProof;
            let encryptedInput: { handles: any[] } = { handles: [] };
            if (withProof) {
              encryptedInputWithProof = await fhevm
                .createEncryptedInput(this.token.target, caller.address)
                .addAddress(this.holder.address)
                .addAddress(this.subaccount.address)
                .add64(10000)
                .encrypt();
            } else {
              let tx = await this.token.connect(caller).createEncryptedAddress(this.holder.address);
              encryptedInput.handles.push(
                (await tx.wait()).logs.filter((log: any) => log.fragment?.name === 'EncryptedAddressCreated')[0]
                  .args[0],
              );

              tx = await this.token.connect(caller).createEncryptedAddress(this.subaccount);
              encryptedInput.handles.push(
                (await tx.wait()).logs.filter((log: any) => log.fragment?.name === 'EncryptedAddressCreated')[0]
                  .args[0],
              );

              tx = await this.token.connect(caller).createEncryptedAmount(10000);
              encryptedInput.handles.push(
                (await tx.wait()).logs.filter((log: any) => log.fragment?.name === 'EncryptedAmountCreated')[0].args[0],
              );
            }

            const args = [
              this.recipient.address,
              (withProof ? encryptedInputWithProof : encryptedInput)?.handles[0],
              (withProof ? encryptedInputWithProof : encryptedInput)?.handles[1],
              (withProof ? encryptedInputWithProof : encryptedInput)?.handles[2],
            ];
            if (transferFrom) {
              args.unshift(this.holder.address);
            }
            // An empty input proof makes the token use the handles as existing handles the caller must be allowed to use.
            args.push(withProof ? encryptedInputWithProof?.inputProof : '0x');

            const tx = await doConfidentialTransferOmnibus(this.token.connect(caller), transferFrom, args);
            const omnibusConfidentialTransferEvent = (await tx.wait()).logs.filter(
              (log: any) => log.fragment?.name === 'OmnibusConfidentialTransfer',
            )[0];
            await expect(
              fhevm.userDecryptEuint(
                FhevmType.euint64,
                omnibusConfidentialTransferEvent.args[4],
                this.token.target,
                this.holder,
              ),
            ).to.eventually.equal(0);

            await expect(
              this.acl.isAllowed(omnibusConfidentialTransferEvent.args[2], this.holder),
            ).to.eventually.be.true;
            await expect(
              this.acl.isAllowed(omnibusConfidentialTransferEvent.args[2], this.recipient),
            ).to.eventually.be.true;
          });
        });
      }
    });
  }

  describe('omnibus transfer from a contract with existing handles', function () {
    beforeEach(async function () {
      this.forwarder = await ethers.deployContract('ERC7984OmnibusForwarderMock');
      await this.token['$_mint(address,uint64)'](this.forwarder.target, 1000);
    });

    it('normal transfer', async function () {
      const tx = this.forwarder.forward(
        this.token.target,
        this.recipient.address,
        this.holder.address,
        this.subaccount.address,
        100,
      );

      const omnibusConfidentialTransferEventArgs = await callAndGetResultFromEmitter(
        tx,
        this.token,
        'OmnibusConfidentialTransfer(address,address,bytes32,bytes32,bytes32)',
      );
      expect(omnibusConfidentialTransferEventArgs[0]).to.equal(this.forwarder.target);
      expect(omnibusConfidentialTransferEventArgs[1]).to.equal(this.recipient.address);

      await expect(
        fhevm.userDecryptEaddress(omnibusConfidentialTransferEventArgs[2], this.token.target, this.recipient),
      ).to.eventually.equal(this.holder.address);
      await expect(
        fhevm.userDecryptEaddress(omnibusConfidentialTransferEventArgs[3], this.token.target, this.recipient),
      ).to.eventually.equal(this.subaccount.address);
      await expect(
        fhevm.userDecryptEuint(
          FhevmType.euint64,
          omnibusConfidentialTransferEventArgs[4],
          this.token.target,
          this.recipient,
        ),
      ).to.eventually.equal(100);
    });
  });

  describe('_confidentialTransferFromOmnibus', function () {
    beforeEach(async function () {
      // Handles are allowed to the token and holder, not to operator or subaccount.
      [this.senderHandle] = await callAndGetResult(
        this.token.connect(this.holder).createEncryptedAddress(this.holder.address),
        'EncryptedAddressCreated',
      );
      [this.recipientHandle] = await callAndGetResult(
        this.token.connect(this.holder).createEncryptedAddress(this.subaccount.address),
        'EncryptedAddressCreated',
      );
      [this.amountHandle] = await callAndGetResult(
        this.token.connect(this.holder).createEncryptedAmount(95),
        'EncryptedAmountCreated',
      );
    });

    it('authorizes explicit operator without requiring caller ACL on amount', async function () {
      await setOperator(this.token, this.holder, this.operator.address, 999999999999);

      const tx = this.token
        .connect(this.subaccount)
        .$_confidentialTransferFromOmnibus(
          this.operator.address,
          this.holder.address,
          this.recipient.address,
          this.senderHandle,
          this.recipientHandle,
          this.amountHandle,
        );

      await expect(tx).to.changeConfidentialBalances(this.token, [this.holder, this.recipient], [-95n, 95n]);
      await expect(tx)
        .to.emit(this.token, 'OmnibusConfidentialTransfer')
        .withArgs(this.holder.address, this.recipient.address, this.senderHandle, this.recipientHandle, anyValue);
    });

    it('reverts when explicit operator is not authorized', async function () {
      await expect(
        this.token
          .connect(this.holder)
          .$_confidentialTransferFromOmnibus(
            this.operator.address,
            this.holder.address,
            this.recipient.address,
            this.senderHandle,
            this.recipientHandle,
            this.amountHandle,
          ),
      )
        .to.be.revertedWithCustomError(this.token, 'ERC7984UnauthorizedSpender')
        .withArgs(this.holder.address, this.operator.address);
    });
  });

  shouldBehaveLikeERC7984(name, symbol, decimals, { holderInitialBalance: 1000 });
});

const doConfidentialTransferOmnibus = (token: any, transferFrom: boolean, args: any[]): any => {
  const functionSignature = transferFrom
    ? 'confidentialTransferFromOmnibus(address,address,bytes32,bytes32,bytes32,bytes)'
    : 'confidentialTransferOmnibus(address,bytes32,bytes32,bytes32,bytes)';

  return token[functionSignature](...args);
};
