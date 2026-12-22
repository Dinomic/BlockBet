package com.dinomic.blockbet;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.springframework.core.io.ClassPathResource;

import java.util.ArrayList;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * The calls BetContractService encodes must exist in the compiled contract. If BlockBetSimplePool.sol changes
 * and the .abi is recompiled, this fails when a signature the backend uses is gone or changed.
 */
class SimplePoolAbiTest {

    private static List<String> signatures() throws Exception {
        JsonNode abi = new ObjectMapper().readTree(
            new ClassPathResource("contracts/simple/BlockBetSimplePool.abi").getInputStream());
        List<String> result = new ArrayList<>();
        for (JsonNode entry : abi) {
            if (!"function".equals(entry.path("type").asText())) {
                continue;
            }
            List<String> types = new ArrayList<>();
            entry.path("inputs").forEach(input -> types.add(input.path("type").asText()));
            result.add(entry.path("name").asText() + "(" + String.join(",", types) + ")");
        }
        return result;
    }

    @Test
    void writeFunctionsMatchWhatTheBackendSends() throws Exception {
        List<String> signatures = signatures();
        assertTrue(signatures.contains("createBet(string[],uint256,uint256)"), signatures.toString());
        assertTrue(signatures.contains("placeBet(uint256,uint8)"), signatures.toString());
        assertTrue(signatures.contains("resolve(uint256,uint8)"), signatures.toString());
        assertTrue(signatures.contains("refundExpired(uint256)"), signatures.toString());
        assertTrue(signatures.contains("claim(uint256)"), signatures.toString());
    }

    /** The stake is a token, taken with transferFrom: placeBet must not take ETH, and the token is set at deployment. */
    @Test
    void stakesAreTokensNotEth() throws Exception {
        JsonNode abi = new ObjectMapper().readTree(
            new ClassPathResource("contracts/simple/BlockBetSimplePool.abi").getInputStream());
        boolean constructorTakesToken = false;
        for (JsonNode entry : abi) {
            if ("constructor".equals(entry.path("type").asText())) {
                List<String> types = new ArrayList<>();
                entry.path("inputs").forEach(input -> types.add(input.path("type").asText()));
                constructorTakesToken = types.equals(List.of("address"));
            }
            if ("function".equals(entry.path("type").asText())) {
                assertTrue(!"payable".equals(entry.path("stateMutability").asText()),
                    entry.path("name").asText() + " must not be payable");
            }
        }
        assertTrue(constructorTakesToken, "the constructor must take the token address");
    }

    @Test
    void eventsMatchWhatTheBackendReads() throws Exception {
        JsonNode abi = new ObjectMapper().readTree(
            new ClassPathResource("contracts/simple/BlockBetSimplePool.abi").getInputStream());
        List<String> events = new ArrayList<>();
        for (JsonNode entry : abi) {
            if (!"event".equals(entry.path("type").asText())) {
                continue;
            }
            List<String> types = new ArrayList<>();
            entry.path("inputs").forEach(input -> types.add(input.path("type").asText()));
            events.add(entry.path("name").asText() + "(" + String.join(",", types) + ")");
        }
        assertTrue(events.contains("BetCreated(uint256,address,uint256,uint256)"), events.toString());
        assertTrue(events.contains("InternalPayout(uint256,address,uint256)"), events.toString());
        assertTrue(events.contains("BetResolved(uint256,uint8,uint256,uint256)"), events.toString());
    }

    @Test
    void readFunctionsTakeTheBetId() throws Exception {
        List<String> signatures = signatures();
        assertTrue(signatures.contains("getMarket(uint256)"), signatures.toString());
        assertTrue(signatures.contains("getState(uint256)"), signatures.toString());
        assertTrue(signatures.contains("claimable(uint256,address)"), signatures.toString());
        assertTrue(signatures.contains("claimed(uint256,address)"), signatures.toString());
    }

    @Test
    void readFunctionsReturnWhatTheBackendDecodes() throws Exception {
        JsonNode abi = new ObjectMapper().readTree(
            new ClassPathResource("contracts/simple/BlockBetSimplePool.abi").getInputStream());
        for (JsonNode entry : abi) {
            List<String> outputs = new ArrayList<>();
            entry.path("outputs").forEach(output -> outputs.add(output.path("type").asText()));
            if ("getMarket".equals(entry.path("name").asText())) {
                assertTrue(outputs.equals(List.of("address", "string[]", "uint256", "uint256")), outputs.toString());
            }
            if ("getState".equals(entry.path("name").asText())) {
                assertTrue(outputs.equals(List.of("uint8", "uint8", "uint256[]", "uint256")), outputs.toString());
            }
        }
    }
}
