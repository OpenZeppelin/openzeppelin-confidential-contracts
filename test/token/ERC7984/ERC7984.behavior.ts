import { getAcl } from '../../helpers/acl';
import { MAX_UINT48 } from '../../helpers/constants';
import { UNLIMITED_OPERATOR, setOperator } from '../../helpers/erc7984';
import { callAndGetResult, callAndGetResults } from '../../helpers/event';
import { INTERFACE_IDS, INVALID_ID } from '../../helpers/interface';
import { product } from '../../helpers/iterate';
import { generators as random } from '../../helpers/random';
import { FhevmType } from '@fhevm/hardhat-plugin';
import { anyValue } from '@nomicfoundation/hardhat-chai-matchers/withArgs';
import { expect } from 'chai';
import { ethers, fhevm } from 'hardhat';

const amountToMint = 1000n;

const encryptedAmount = (contract: any, user: any, amount: any) =>
  fhevm.createEncryptedInput(contract.target, user.address).add64(amount).encrypt();

// Shared behavior for ERC7984 tokens. Callers must deploy `this.token`. Holder (account[0]) must not be
// minted more than 1000 tokens.
export function shouldBehaveLikeERC7984(name: string, symbol: string, decimals: number, opts: any = {}) {
  describe('behaves like ERC7984', function () {
    beforeEach(async function () {
      const accounts = await ethers.getSigners();
      [this.holder, this.recipient, this.operator, this.anyone] = accounts;

      // standardize holder initial balance to 1000
      expect(opts.holderInitialBalance ?? 0n).to.be.at.most(amountToMint);
      await this.token.$_mint(this.holder, amountToMint - BigInt(opts.holderInitialBalance ?? 0));

      // User decryption requires both the user and the token to be persistently allowed on the handle
      this.acl = await getAcl();
    });

    describe('constructor', function () {
      it('sets the name', async function () {
        await expect(this.token.name()).to.eventually.equal(name);
      });

      it('sets the symbol', async function () {
        await expect(this.token.symbol()).to.eventually.equal(symbol);
      });

      it('sets the decimals', async function () {
        await expect(this.token.decimals()).to.eventually.equal(decimals);
      });
    });

    describe('ERC165', function () {
      it('should support interface', async function () {
        await expect(this.token.supportsInterface(INTERFACE_IDS.ERC7984)).to.eventually.be.true;
        await expect(this.token.supportsInterface(INTERFACE_IDS.ERC7984ERC20Wrapper)).to.eventually.equal(
          !!opts.supportsERC7984ERC20Wrapper,
        );
        await expect(this.token.supportsInterface(INTERFACE_IDS.ERC7984RWA)).to.eventually.equal(
          !!opts.supportsERC7984RWA,
        );
      });

      it('should not support interface', async function () {
        await expect(this.token.supportsInterface(INVALID_ID)).to.eventually.be.false;
      });
    });

    describe('confidentialBalanceOf', function () {
      it('handle can be decrypted by owner', async function () {
        const balanceOfHandleHolder = await this.token.confidentialBalanceOf(this.holder);
        await expect(this.acl.persistAllowed(balanceOfHandleHolder, this.token)).to.eventually.be.true;
        await expect(this.acl.persistAllowed(balanceOfHandleHolder, this.holder)).to.eventually.be.true;
      });

      it('handle cannot be decrypted by non-owner', async function () {
        const balanceOfHandleHolder = await this.token.confidentialBalanceOf(this.holder);
        await expect(this.acl.persistAllowed(balanceOfHandleHolder, this.anyone)).to.eventually.be.false;
      });
    });

    describe('setOperator', function () {
      it('sets the operator', async function () {
        const timestamp = (await ethers.provider.getBlock('latest'))!.timestamp + 100;

        await expect(setOperator(this.token, this.holder, this.operator.address, timestamp))
          .to.emit(this.token, 'OperatorSet')
          .withArgs(this.holder.address, this.operator.address, timestamp, UNLIMITED_OPERATOR);

        await expect(this.token.isOperator(this.holder, this.operator)).to.eventually.deep.equal([
          true,
          UNLIMITED_OPERATOR,
        ]);
      });

      it('holder is its own operator', async function () {
        await expect(this.token.isOperator(this.holder, this.holder)).to.eventually.deep.equal([
          true,
          UNLIMITED_OPERATOR,
        ]);
      });

      it('reverts when holder is the operator', async function () {
        const timestamp = (await ethers.provider.getBlock('latest'))!.timestamp + 100;

        await expect(setOperator(this.token, this.holder, this.holder.address, timestamp))
          .to.be.revertedWithCustomError(this.token, 'ERC7984InvalidOperator')
          .withArgs(this.holder.address);
      });

      it('reverts when operator is the zero address', async function () {
        await expect(setOperator(this.token, this.holder, ethers.ZeroAddress, 0))
          .to.be.revertedWithCustomError(this.token, 'ERC7984InvalidOperator')
          .withArgs(ethers.ZeroAddress);
      });
    });

    describe('operator limit', function () {
      const until = 2n ** 48n - 1n;

      // Transfers `amount` from the holder to the recipient, as the operator.
      const transferFrom = async function (this: any, amount: number) {
        const input = await fhevm
          .createEncryptedInput(await this.token.getAddress(), this.operator.address)
          .add64(amount)
          .encrypt();

        return this.token
          .connect(this.operator)
          ['confidentialTransferFrom(address,address,bytes32,bytes)'](
            this.holder,
            this.recipient,
            input.handles[0],
            input.inputProof,
          );
      };

      const decrypt = async function (this: any, handle: string, account: any) {
        return fhevm.userDecryptEuint(FhevmType.euint64, handle, await this.token.getAddress(), account);
      };

      describe('without a limit', function () {
        beforeEach(async function () {
          await setOperator(this.token, this.holder, this.operator.address, until);
        });

        it('registers the unlimited sentinel', async function () {
          await expect(this.token.isOperator(this.holder, this.operator)).to.eventually.deep.equal([
            true,
            UNLIMITED_OPERATOR,
          ]);
        });

        it('does not constrain the operator', async function () {
          await transferFrom.call(this, 600);
          await transferFrom.call(this, 400);

          await expect(
            decrypt.call(this, await this.token.confidentialBalanceOf(this.recipient), this.recipient),
          ).to.eventually.equal(1000);
          await expect(this.token.isOperator(this.holder, this.operator)).to.eventually.deep.equal([
            true,
            UNLIMITED_OPERATOR,
          ]);
        });
      });

      describe('with a limit', function () {
        beforeEach(async function () {
          await setOperator(this.token, this.holder, this.operator.address, until, 300);
        });

        it('limit is decryptable by the holder and the operator', async function () {
          const [, limit] = await this.token.isOperator(this.holder, this.operator);

          await expect(decrypt.call(this, limit, this.holder)).to.eventually.equal(300);
          await expect(decrypt.call(this, limit, this.operator)).to.eventually.equal(300);
          await expect(this.acl.persistAllowed(limit, this.anyone)).to.eventually.be.false;
        });

        it('a transfer within the limit consumes it', async function () {
          await transferFrom.call(this, 100);

          await expect(
            decrypt.call(this, await this.token.confidentialBalanceOf(this.recipient), this.recipient),
          ).to.eventually.equal(100);

          const [, limit] = await this.token.isOperator(this.holder, this.operator);
          await expect(decrypt.call(this, limit, this.holder)).to.eventually.equal(200);
          await expect(decrypt.call(this, limit, this.operator)).to.eventually.equal(200);
        });

        it('the limit is consumed across transfers', async function () {
          await transferFrom.call(this, 100);
          await transferFrom.call(this, 200);

          await expect(
            decrypt.call(this, await this.token.confidentialBalanceOf(this.recipient), this.recipient),
          ).to.eventually.equal(300);

          const [, limit] = await this.token.isOperator(this.holder, this.operator);
          await expect(decrypt.call(this, limit, this.holder)).to.eventually.equal(0);
        });

        it('a transfer over the limit moves nothing and leaves the limit untouched', async function () {
          await transferFrom.call(this, 301);

          await expect(
            decrypt.call(this, await this.token.confidentialBalanceOf(this.holder), this.holder),
          ).to.eventually.equal(1000);

          const [, limit] = await this.token.isOperator(this.holder, this.operator);
          await expect(decrypt.call(this, limit, this.holder)).to.eventually.equal(300);
        });

        it('a transfer over the holder balance moves nothing and leaves the limit untouched', async function () {
          await setOperator(this.token, this.holder, this.operator.address, until, 1500);

          await transferFrom.call(this, 1200);

          await expect(
            decrypt.call(this, await this.token.confidentialBalanceOf(this.holder), this.holder),
          ).to.eventually.equal(1000);

          const [, limit] = await this.token.isOperator(this.holder, this.operator);
          await expect(decrypt.call(this, limit, this.holder)).to.eventually.equal(1500);
        });

        describe('with callback', function () {
          // Transfers `amount` from the holder to `to` as the operator, with the given callback `data`.
          const transferFromAndCall = async function (this: any, to: any, amount: number, data: string) {
            const input = await fhevm
              .createEncryptedInput(await this.token.getAddress(), this.operator.address)
              .add64(amount)
              .encrypt();

            return this.token
              .connect(this.operator)
              ['confidentialTransferFromAndCall(address,address,bytes32,bytes,bytes)'](
                this.holder,
                to,
                input.handles[0],
                input.inputProof,
                data,
              );
          };

          it('a transfer over the limit moves nothing and leaves the limit untouched', async function () {
            await transferFromAndCall.call(this, this.recipient, 301, '0x');

            await expect(
              decrypt.call(this, await this.token.confidentialBalanceOf(this.holder), this.holder),
            ).to.eventually.equal(1000);

            const [, limit] = await this.token.isOperator(this.holder, this.operator);
            await expect(decrypt.call(this, limit, this.holder)).to.eventually.equal(300);
          });

          it('a transfer accepted by the receiver consumes the limit', async function () {
            const receiver = await ethers.deployContract('ERC7984ReceiverMock');

            await transferFromAndCall.call(
              this,
              receiver,
              200,
              ethers.AbiCoder.defaultAbiCoder().encode(['uint8'], [1]),
            );

            await expect(
              decrypt.call(this, await this.token.confidentialBalanceOf(this.holder), this.holder),
            ).to.eventually.equal(800);

            const [, limit] = await this.token.isOperator(this.holder, this.operator);
            await expect(decrypt.call(this, limit, this.holder)).to.eventually.equal(100);
          });

          it('a transfer rejected by the receiver reverts and leaves the limit untouched', async function () {
            const receiver = await ethers.deployContract('ERC7984ReceiverMock');

            await expect(
              transferFromAndCall.call(this, receiver, 200, ethers.AbiCoder.defaultAbiCoder().encode(['uint8'], [0])),
            )
              .to.be.revertedWithCustomError(this.token, 'ERC7984InvalidReceiver')
              .withArgs(receiver.target);

            const [, limit] = await this.token.isOperator(this.holder, this.operator);
            await expect(decrypt.call(this, limit, this.holder)).to.eventually.equal(300);
          });
        });
      });

      describe('with a reentrant operator', function () {
        beforeEach(async function () {
          this.reentrant = await ethers.deployContract('ERC7984ReentrantOperatorMock');
        });

        // The operator spends `amount`, then `reentrantAmount` again from within its transfer callback.
        for (const { limit, amount, reentrantAmount, moved, remaining } of [
          { limit: 500, amount: 200, reentrantAmount: 200, moved: 400, remaining: 100 },
          { limit: 300, amount: 200, reentrantAmount: 200, moved: 200, remaining: 100 },
          { limit: 300, amount: 300, reentrantAmount: 300, moved: 300, remaining: 0 },
        ]) {
          it(`spends ${amount} then ${reentrantAmount} with a limit of ${limit}`, async function () {
            await setOperator(this.token, this.holder, this.reentrant.target, until, limit);

            const input = await fhevm
              .createEncryptedInput(await this.token.getAddress(), await this.reentrant.getAddress())
              .add64(amount)
              .add64(reentrantAmount)
              .encrypt();
            await this.reentrant.spend(this.token, this.holder, input.handles[0], input.handles[1], input.inputProof);

            await expect(
              decrypt.call(this, await this.token.confidentialBalanceOf(this.holder), this.holder),
            ).to.eventually.equal(1000 - moved);

            const [, newLimit] = await this.token.isOperator(this.holder, this.reentrant);
            await expect(decrypt.call(this, newLimit, this.holder)).to.eventually.equal(remaining);
          });
        }

        it('the in-flight limit is only transiently accessible to the holder and the operator', async function () {
          await setOperator(this.token, this.holder, this.reentrant.target, until, 500);

          const input = await fhevm
            .createEncryptedInput(await this.token.getAddress(), await this.reentrant.getAddress())
            .add64(200)
            .add64(200)
            .encrypt();
          await this.reentrant.spend(this.token, this.holder, input.handles[0], input.handles[1], input.inputProof);

          // During the callback, both could access the limit left by the outer spend.
          await expect(this.reentrant.operatorCouldAccessInFlightLimit()).to.eventually.be.true;
          await expect(this.reentrant.holderCouldAccessInFlightLimit()).to.eventually.be.true;

          // After the transaction, that limit was replaced and nobody holds a persistent permission on it.
          const acl = await getAcl();
          const inFlightLimit = await this.reentrant.inFlightLimit();
          const [, finalLimit] = await this.token.isOperator(this.holder, this.reentrant);
          expect(finalLimit).to.not.equal(inFlightLimit);
          await expect(acl.isAllowed(inFlightLimit, this.holder)).to.eventually.be.false;
          await expect(acl.isAllowed(inFlightLimit, this.reentrant)).to.eventually.be.false;
          await expect(acl.isAllowed(finalLimit, this.holder)).to.eventually.be.true;
          await expect(acl.isAllowed(finalLimit, this.reentrant)).to.eventually.be.true;
        });
      });

      describe('with a zero limit', function () {
        for (const withProof of [true, false]) {
          it(`${
            withProof ? 'an encrypted zero' : 'an empty handle'
          } registers an operator that can move nothing`, async function () {
            if (withProof) {
              await setOperator(this.token, this.holder, this.operator.address, until, 0);
            } else {
              await this.token.connect(this.holder).setOperator(this.operator.address, until, ethers.ZeroHash, '0x');
            }

            const [isOperator, limit] = await this.token.isOperator(this.holder, this.operator);
            expect(isOperator).to.be.true;
            expect(limit).to.not.equal(UNLIMITED_OPERATOR);

            await transferFrom.call(this, 100);

            await expect(
              decrypt.call(this, await this.token.confidentialBalanceOf(this.holder), this.holder),
            ).to.eventually.equal(1000);

            const [, newLimit] = await this.token.isOperator(this.holder, this.operator);
            await expect(decrypt.call(this, newLimit, this.holder)).to.eventually.equal(0);
          });
        }
      });
    });

    describe('transfer', function () {
      for (const [operator, callback, memo] of product(
        [undefined, 'self', 'operator'], // operator. this[self] is undefined so sender falls back to from in {callTransfer}
        [undefined, '0x'], // callback
        [undefined, random.bytes32()], // memo
      )) {
        const fnName = ['confidentialTransfer', operator && 'From', callback && 'AndCall'].filter(Boolean).join('');

        // An empty input proof makes the token use `amount` as an existing handle the sender must be allowed to use.
        const callTransfer = (
          contract: any,
          from: any,
          to: any,
          amount: any,
          sender: any = from,
          callbackData = callback,
        ) =>
          contract.connect(sender)[fnName](
            ...[
              operator && from,
              to,
              amount.handles?.[0] ?? amount,
              ethers.Typed.bytes(amount.inputProof ?? '0x'), // input proof
              callbackData && ethers.Typed.bytes(callbackData), // callback data
              memo && ethers.Typed.bytes32(memo),
            ].filter(Boolean),
          );

        describe(`${fnName} - called by ${
          operator == 'operator' ? 'operator' : 'sender'
        }, callback: ${!!callback}, memo: ${!!memo}`, function () {
          beforeEach(async function () {
            if (operator === 'operator') {
              await setOperator(this.token, this.holder, this.operator, MAX_UINT48);
            }
          });

          for (const sufficientBalance of [true, false]) {
            it(`${sufficientBalance ? 'sufficient' : 'insufficient'} balance`, async function () {
              const amount = sufficientBalance ? 100n : 1_000_000n;
              const eamount = await encryptedAmount(this.token, this[operator] ?? this.holder, amount);

              const txPromise = callTransfer(this.token, this.holder, this.recipient, eamount, this[operator]);
              await expect(txPromise).to.changeConfidentialBalances(
                this.token,
                [this.holder, this.recipient],
                sufficientBalance ? [-amount, amount] : [0n, 0n],
              );

              const [from, to, transferAmountHandle, emittedMemo] = await callAndGetResult(
                txPromise,
                'ConfidentialTransfer',
              );
              expect(from).to.equal(this.holder.address);
              expect(to).to.equal(this.recipient.address);
              expect(emittedMemo).to.equal(memo ?? ethers.ZeroHash);

              await expect(fhevm.debugger.decryptEuint(FhevmType.euint64, transferAmountHandle)).to.eventually.equal(
                sufficientBalance ? amount : 0n,
              );

              await expect(this.acl.persistAllowed(transferAmountHandle, this.token)).to.eventually.be.true;
              await expect(this.acl.persistAllowed(transferAmountHandle, this.holder)).to.eventually.be.true;
              await expect(this.acl.persistAllowed(transferAmountHandle, this.recipient)).to.eventually.be.true;
              // Other can not reencrypt the transfer amount
              await expect(this.acl.persistAllowed(transferAmountHandle, this.operator)).to.eventually.be.false;

              const holderBalanceHandle = await this.token.confidentialBalanceOf(this.holder);
              await expect(this.acl.persistAllowed(holderBalanceHandle, this.token)).to.eventually.be.true;
              await expect(this.acl.persistAllowed(holderBalanceHandle, this.holder)).to.eventually.be.true;

              const recipientBalanceHandle = await this.token.confidentialBalanceOf(this.recipient);
              await expect(this.acl.persistAllowed(recipientBalanceHandle, this.token)).to.eventually.be.true;
              await expect(this.acl.persistAllowed(recipientBalanceHandle, this.recipient)).to.eventually.be.true;
            });
          }

          operator === 'operator' &&
            it('fails without operator approval', async function () {
              const amount = await encryptedAmount(this.token, this.anyone, 100n);
              await expect(callTransfer(this.token, this.holder, this.recipient, amount, this.anyone))
                .to.be.revertedWithCustomError(this.token, 'ERC7984UnauthorizedSpender')
                .withArgs(this.holder, this.anyone);
            });

          // memo does not affect this test
          !memo &&
            it('from address with no balance', async function () {
              if (operator === 'operator') {
                await setOperator(this.token, this.anyone, this.operator, MAX_UINT48);
              }

              const eamount = await encryptedAmount(this.token, this[operator] ?? this.anyone, 100n);
              const txPromise = callTransfer(this.token, this.anyone, this.recipient, eamount, this[operator]);

              await expect(txPromise).to.changeConfidentialBalances(
                this.token,
                [this.anyone, this.recipient],
                [0n, 0n],
              );
            });

          // memo does not affect this test
          !memo &&
            it('to zero address', async function () {
              const eamount = await encryptedAmount(this.token, this[operator] ?? this.holder, 0n);

              await expect(callTransfer(this.token, this.holder, ethers.ZeroAddress, eamount, this[operator]))
                .to.be.revertedWithCustomError(this.token, 'ERC7984InvalidReceiver')
                .withArgs(ethers.ZeroAddress);
            });

          operator !== 'operator' &&
            it('full balance', async function () {
              const fullBalanceHandle = await this.token.confidentialBalanceOf(this.holder);

              await expect(
                callTransfer(this.token, this.holder, this.recipient, fullBalanceHandle),
              ).to.changeConfidentialBalances(this.token, [this.holder, this.recipient], [-1000n, 1000n]);
            });

          it('other user balance should revert', async function () {
            await this.token.$_mint(this.recipient, 100n);

            const recipientBalanceHandle = await this.token.confidentialBalanceOf(this.recipient);
            await expect(callTransfer(this.token, this.holder, this.recipient, recipientBalanceHandle, this[operator]))
              .to.be.revertedWithCustomError(this.token, 'SenderNotAllowedToUseHandle')
              .withArgs(recipientBalanceHandle, this[operator] ?? this.holder);
          });

          callback &&
            describe('with callback', function () {
              beforeEach(async function () {
                this.recipientContract = await ethers.deployContract('ERC7984ReceiverMock');
              });

              it('with callback accepting the transfer', async function () {
                const amount = 100n;
                const eamount = await encryptedAmount(this.token, this[operator] ?? this.holder, amount);

                const txPromise = callTransfer(
                  this.token,
                  this.holder,
                  this.recipientContract,
                  eamount,
                  this[operator],
                  ethers.AbiCoder.defaultAbiCoder().encode(['uint8'], [1]),
                );
                await expect(txPromise).to.changeConfidentialBalances(
                  this.token,
                  [this.holder, this.recipientContract],
                  [-amount, amount],
                );

                // Verify event contents
                await expect(txPromise).to.emit(this.recipientContract, 'ConfidentialTransferCallback').withArgs(true);
                const transferEvents = await callAndGetResults(txPromise, 'ConfidentialTransfer');
                expect(transferEvents).to.have.lengthOf(1);
                const [transferEvent] = transferEvents;

                expect(transferEvent.from).to.equal(this.holder);
                expect(transferEvent.to).to.equal(this.recipientContract);
                expect(transferEvent.memo).to.equal(memo ?? ethers.ZeroHash);
                await expect(fhevm.debugger.decryptEuint(FhevmType.euint64, transferEvent.amount)).to.eventually.equal(
                  amount,
                );
                await expect(this.acl.persistAllowed(transferEvent.amount, this.token)).to.eventually.be.true;
                await expect(this.acl.persistAllowed(transferEvent.amount, this.holder)).to.eventually.be.true;
                await expect(this.acl.persistAllowed(transferEvent.amount, this.recipientContract)).to.eventually.be
                  .true;
              });

              it('with callback rejecting the transfer', async function () {
                const eamount = await encryptedAmount(this.token, this[operator] ?? this.holder, 100n);

                await expect(
                  callTransfer(
                    this.token,
                    this.holder,
                    this.recipientContract,
                    eamount,
                    this[operator],
                    ethers.AbiCoder.defaultAbiCoder().encode(['uint8'], [0]),
                  ),
                )
                  .to.be.revertedWithCustomError(this.token, 'ERC7984InvalidReceiver')
                  .withArgs(this.recipientContract);
              });

              it('to a contract that does not implement the callback', async function () {
                const eamount = await encryptedAmount(this.token, this[operator] ?? this.holder, 100n);

                await expect(callTransfer(this.token, this.holder, this.acl, eamount, this[operator]))
                  .to.be.revertedWithCustomError(this.token, 'ERC7984InvalidReceiver')
                  .withArgs(this.acl);
              });

              it('with callback reverting without a reason', async function () {
                const eamount = await encryptedAmount(this.token, this[operator] ?? this.holder, 100n);

                await expect(
                  callTransfer(
                    this.token,
                    this.holder,
                    this.recipientContract,
                    eamount,
                    this[operator],
                    ethers.AbiCoder.defaultAbiCoder().encode(['uint8'], [3]),
                  ),
                )
                  .to.be.revertedWithCustomError(this.token, 'ERC7984InvalidReceiver')
                  .withArgs(this.recipientContract);
              });

              it('with callback reverting with a custom error', async function () {
                const eamount = await encryptedAmount(this.token, this[operator] ?? this.holder, 100n);

                await expect(
                  callTransfer(
                    this.token,
                    this.holder,
                    this.recipientContract,
                    eamount,
                    this[operator],
                    ethers.AbiCoder.defaultAbiCoder().encode(['uint8'], [2]),
                  ),
                )
                  .to.be.revertedWithCustomError(this.recipientContract, 'InvalidInput')
                  .withArgs(2);
              });

              it('to an EOA', async function () {
                const amount = 100n;
                const eamount = await encryptedAmount(this.token, this[operator] ?? this.holder, amount);

                await expect(
                  callTransfer(this.token, this.holder, this.recipient, eamount, this[operator], '0x'),
                ).to.changeConfidentialBalances(this.token, [this.holder, this.recipient], [-amount, amount]);
              });
            });
        });
      }

      it('internal function reverts on from/to address zero', async function () {
        const encryptedInput = await encryptedAmount(this.token, this.holder, 100n);

        await expect(
          this.token
            .connect(this.holder)
            .$_transfer(ethers.ZeroAddress, this.recipient, encryptedInput.handles[0], encryptedInput.inputProof),
        )
          .to.be.revertedWithCustomError(this.token, 'ERC7984InvalidSender')
          .withArgs(ethers.ZeroAddress);

        await expect(
          this.token
            .connect(this.holder)
            .$_transfer(this.holder, ethers.ZeroAddress, encryptedInput.handles[0], encryptedInput.inputProof),
        )
          .to.be.revertedWithCustomError(this.token, 'ERC7984InvalidReceiver')
          .withArgs(ethers.ZeroAddress);
      });
    });
  });
}
