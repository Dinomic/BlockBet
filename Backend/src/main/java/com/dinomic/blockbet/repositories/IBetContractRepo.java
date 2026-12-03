package com.dinomic.blockbet.repositories;

import com.dinomic.blockbet.daos.BetContract;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import org.springframework.stereotype.Repository;

import java.util.Optional;

@Repository
public interface IBetContractRepo extends JpaRepository<BetContract, Long> {
    Optional<BetContract> findByCodeHash(String codeHash);

    /**
     * Takes a PostgreSQL advisory lock shared by every backend instance and released when the current
     * transaction ends (commit or rollback). It must be called inside a transaction. The select wrapper is
     * only there because pg_advisory_xact_lock returns void, which JPA cannot read as a result.
     */
    @Query(value = "SELECT count(*) FROM (SELECT pg_advisory_xact_lock(:key)) AS locked", nativeQuery = true)
    long lockAdvisory(@Param("key") long key);
}
